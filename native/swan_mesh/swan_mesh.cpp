// Swan scene sensing on Godot's existing OpenXR instance/session.
// Khronos OpenXR headers 1.1.63: XR_BD_spatial_mesh + XR_BD_spatial_sensing.
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/open_xrapi_extension.hpp>
#include <godot_cpp/classes/open_xr_extension_wrapper.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>
#include <openxr/openxr.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include "sdk_mesh_trace.h"

using namespace godot;

class SwanMesh : public OpenXRExtensionWrapper {
    GDCLASS(SwanMesh, OpenXRExtensionWrapper)
    bool mesh_enabled = false, sensing_enabled = false, future_enabled = false;
    bool functions_ready = false, session_running = false, wanted = false;
    bool running = false, dirty = true, failed = false;
    bool local_floor_enabled = false, floor_ready = false;
    float floor_y = 0;
    const char *floor_source = "unavailable";
    uint64_t last_floor_query = 0;
    XrSpace stage_floor_space = XR_NULL_HANDLE;
    XrSpace local_floor_space = XR_NULL_HANDLE;
    PFN_xrLocateSpace locate_space = nullptr;
    PFN_xrDestroySpace destroy_space = nullptr;
    XrInstance instance = XR_NULL_HANDLE;
    XrSession session = XR_NULL_HANDLE;
    XrSenseDataProviderBD provider = XR_NULL_HANDLE;
    XrSenseDataSnapshotBD snapshot = XR_NULL_HANDLE;
    XrFutureEXT start_future = 0, query_future = 0;
    uint64_t last_query_ms = 0;
    uint64_t epoch = 1;
    XrTime space_change_time = 0;
    int64_t revision = 0;
    static constexpr size_t byte_limit = 128 * 1024 * 1024;
    size_t cursor = 0, total_indices = 0, total_bytes = 0;
    int skipped = 0;
    bool capacity_limited = false, published_capacity_limited = false;
    int published_skipped = 0;
    int64_t published_entities = 0, published_triangles = 0;
    uint64_t observed_ms = 0;
    String trace_app_session;
    SdkMeshTrace sdk_trace;
    XrSpace trace_view_space = XR_NULL_HANDLE;
    uint64_t trace_query_ms = 0, trace_received_ms = 0;
    XrTime trace_query_time = 0, trace_received_time = 0;
    XrSpaceLocation trace_view{XR_TYPE_SPACE_LOCATION};
    std::vector<SdkMeshTrace::Entity> trace_entities;
    std::vector<XrSpatialEntityStateBD> entities;
    Dictionary cache, staging_cache;
    Array latest, staging;
    String status = "Waiting for OpenXR";

#define XR_FUNCTION(name) PFN_##name name = nullptr;
    XR_FUNCTION(xrGetSystemProperties)
    XR_FUNCTION(xrCreateSenseDataProviderBD)
    XR_FUNCTION(xrStartSenseDataProviderAsyncBD)
    XR_FUNCTION(xrStartSenseDataProviderCompleteBD)
    XR_FUNCTION(xrQuerySenseDataAsyncBD)
    XR_FUNCTION(xrQuerySenseDataCompleteBD)
    XR_FUNCTION(xrGetQueriedSenseDataBD)
    XR_FUNCTION(xrGetSpatialEntityComponentDataBD)
    XR_FUNCTION(xrDestroySenseDataSnapshotBD)
    XR_FUNCTION(xrStopSenseDataProviderBD)
    XR_FUNCTION(xrDestroySenseDataProviderBD)
    XR_FUNCTION(xrPollFutureEXT)
    XR_FUNCTION(xrCancelFutureEXT)
#undef XR_FUNCTION

    uint64_t now_ms() const { return Time::get_singleton()->get_ticks_msec(); }
    void report(const String &message) {
        if (status == message) return;
        status = message;
        UtilityFunctions::print("SWAN_MESH ", message);
    }
    bool check(XrResult result, const char *operation) {
        if (XR_SUCCEEDED(result)) return true;
        report(String(operation) + " failed: " + String::num_int64(result));
        failed = true;
        return false;
    }
    bool poll(XrFutureEXT future) {
        XrFuturePollInfoEXT info{XR_TYPE_FUTURE_POLL_INFO_EXT};
        info.future = future;
        XrFuturePollResultEXT result{XR_TYPE_FUTURE_POLL_RESULT_EXT};
        return check(xrPollFutureEXT(instance, &info, &result), "poll")
                && result.state == XR_FUTURE_STATE_READY_EXT;
    }
    void release_snapshot() {
        if (snapshot && xrDestroySenseDataSnapshotBD) xrDestroySenseDataSnapshotBD(snapshot);
        snapshot = XR_NULL_HANDLE;
        entities.clear();
        staging = Array();
        staging_cache = Dictionary();
        trace_entities.clear();
        cursor = 0;
    }
    void cancel(XrFutureEXT &future) {
        if (future && xrCancelFutureEXT && instance) {
            XrFutureCancelInfoEXT info{XR_TYPE_FUTURE_CANCEL_INFO_EXT};
            info.future = future;
            xrCancelFutureEXT(instance, &info);
        }
        future = 0;
    }
    void stop_provider() {
        cancel(query_future);
        cancel(start_future);
        release_snapshot();
        finish_sdk_trace();
        if (provider) {
            if (running) xrStopSenseDataProviderBD(provider);
            xrDestroySenseDataProviderBD(provider);
        }
        provider = XR_NULL_HANDLE;
        running = false;
    }
    void close_provider() {
        stop_provider();
        ++epoch;
        cache = Dictionary();
        latest = Array();
        published_entities = published_triangles = published_skipped = 0;
        published_capacity_limited = false;
        observed_ms = 0;
        ++revision;
        dirty = true;
    }
    void invalidate_floor() {
        floor_ready = false;
        floor_source = "unavailable";
        last_floor_query = 0;
    }
    void destroy_floor_spaces() {
        if (stage_floor_space && destroy_space) destroy_space(stage_floor_space);
        if (local_floor_space && destroy_space) destroy_space(local_floor_space);
        stage_floor_space = XR_NULL_HANDLE;
        local_floor_space = XR_NULL_HANDLE;
        invalidate_floor();
    }
    void arm_sdk_trace() {
        if (trace_app_session.length() != 32) return;
        const String directory = OS::get_singleton()->get_user_data_dir() + "/";
        const String marker = directory + String("record-sdk-mesh");
        FILE *request = std::fopen(marker.utf8().get_data(), "rb");
        if (!request) return;
        std::fclose(request);
        const uint64_t unix_ms = uint64_t(Time::get_singleton()->get_unix_time_from_system() * 1000);
        const String path = directory + String("sdk-mesh-") + String::num_uint64(unix_ms)
                + String("-e") + String::num_uint64(epoch) + String(".swansdk");
        std::array<char, 32> id{};
        const CharString text = trace_app_session.utf8();
        if (text.length() != int(id.size())) return;
        std::copy_n(text.get_data(), id.size(), id.begin());
        if (!sdk_trace.open(path.utf8().get_data(), id, epoch, now_ms(), unix_ms)) {
            UtilityFunctions::printerr("SWAN_SDK_TRACE could not create ", path);
            return;
        }
        if (std::remove(marker.utf8().get_data()) != 0)
            UtilityFunctions::printerr("SWAN_SDK_TRACE could not remove marker");
        if (locate_space && destroy_space) {
            auto create = reinterpret_cast<PFN_xrCreateReferenceSpace>(
                    get_openxr_api()->get_instance_proc_addr("xrCreateReferenceSpace"));
            XrReferenceSpaceCreateInfo view{XR_TYPE_REFERENCE_SPACE_CREATE_INFO};
            view.referenceSpaceType = XR_REFERENCE_SPACE_TYPE_VIEW;
            view.poseInReferenceSpace.orientation.w = 1.f;
            if (create && XR_FAILED(create(session, &view, &trace_view_space)))
                trace_view_space = XR_NULL_HANDLE;
        }
        UtilityFunctions::print("SWAN_SDK_TRACE opened path=", path, " app_session=", trace_app_session,
                " epoch=", epoch);
    }
    void finish_sdk_trace() {
        if (sdk_trace) {
            const bool ended = sdk_trace.close();
            UtilityFunctions::print("SWAN_SDK_TRACE closed epoch=", epoch, " batches=", sdk_trace.count(),
                    " complete=", ended);
        }
        if (trace_view_space && destroy_space) destroy_space(trace_view_space);
        trace_view_space = XR_NULL_HANDLE;
        trace_entities.clear();
    }
    void trace_batch_begin() {
        if (!sdk_trace) return;
        trace_received_ms = now_ms();
        auto api = get_openxr_api();
        trace_received_time = api->get_predicted_display_time();
        trace_view = {XR_TYPE_SPACE_LOCATION};
        auto base = reinterpret_cast<XrSpace>(api->get_play_space());
        if (trace_view_space && base && trace_received_time > 0
                && XR_FAILED(locate_space(trace_view_space, base, trace_received_time, &trace_view)))
            trace_view = {XR_TYPE_SPACE_LOCATION};
        trace_entities.resize(entities.size());
        for (size_t i = 0; i < entities.size(); ++i) {
            const auto &entity = entities[i];
            auto &raw = trace_entities[i];
            std::copy_n(entity.uuid.data, raw.uuid.size(), raw.uuid.begin());
            raw.updated = entity.lastUpdateTime;
        }
    }
    void start_provider() {
        XrSenseDataProviderCreateInfoSpatialMeshBD mesh{
            XR_TYPE_SENSE_DATA_PROVIDER_CREATE_INFO_SPATIAL_MESH_BD};
        mesh.lod = XR_SPATIAL_MESH_LOD_COARSE_BD;
        XrSenseDataProviderCreateInfoBD info{XR_TYPE_SENSE_DATA_PROVIDER_CREATE_INFO_BD};
        info.next = &mesh;
        info.providerType = XR_SENSE_DATA_PROVIDER_TYPE_MESH_BD;
        if (!check(xrCreateSenseDataProviderBD(session, &info, &provider), "create provider")) return;
        arm_sdk_trace();
        XrSenseDataProviderStartInfoBD start{XR_TYPE_SENSE_DATA_PROVIDER_START_INFO_BD};
        if (check(xrStartSenseDataProviderAsyncBD(provider, &start, &start_future), "start async")) {
            report("Starting scene mesh provider");
        }
    }
    bool list_entities() {
        XrQueriedSenseDataGetInfoBD info{XR_TYPE_QUERIED_SENSE_DATA_GET_INFO_BD};
        XrQueriedSenseDataBD data{XR_TYPE_QUERIED_SENSE_DATA_BD};
        if (!check(xrGetQueriedSenseDataBD(snapshot, &info, &data), "entity count")) return false;
        // Bound allocation even if an unexpected runtime returns unreasonable counts.
        if (data.stateCountOutput > 4096) {
            report("Entity limit exceeded");
            failed = true;
            return false;
        }
        entities.resize(data.stateCountOutput);
        for (auto &entity : entities) entity = {XR_TYPE_SPATIAL_ENTITY_STATE_BD};
        data.stateCapacityInput = uint32_t(entities.size());
        data.states = entities.data();
        if (!entities.empty() &&
                !check(xrGetQueriedSenseDataBD(snapshot, &info, &data), "entities")) return false;
        if (data.stateCountOutput > entities.size()) {
            report("Entity count grew during snapshot read");
            failed = true;
            return false;
        }
        entities.resize(data.stateCountOutput);
        cursor = 0;
        total_indices = total_bytes = 0;
        skipped = 0;
        capacity_limited = false;
        trace_batch_begin();
        return true;
    }

    static String entity_key(const XrUuidEXT &uuid) {
        constexpr char hex[] = "0123456789abcdef";
        char key[33]{};
        for (size_t i = 0; i < 16; ++i) {
            key[2 * i] = hex[uuid.data[i] >> 4];
            key[2 * i + 1] = hex[uuid.data[i] & 15];
        }
        return String(key);
    }

    void read_entity(size_t index) {
        const auto &entity = entities[index];
        auto *raw = trace_entities.empty() ? nullptr : &trace_entities[index];
        if (raw) raw->read = SdkMeshTrace::NO_POSE;
        XrSpatialEntityLocationGetInfoBD location_info{XR_TYPE_SPATIAL_ENTITY_LOCATION_GET_INFO_BD};
        location_info.baseSpace = reinterpret_cast<XrSpace>(get_openxr_api()->get_play_space());
        if (!location_info.baseSpace) { ++skipped; return; }
        XrSpatialEntityComponentGetInfoBD info{XR_TYPE_SPATIAL_ENTITY_COMPONENT_GET_INFO_BD};
        info.entityId = entity.entityId;
        info.componentType = XR_SPATIAL_ENTITY_COMPONENT_TYPE_LOCATION_BD;
        info.next = &location_info;
        XrSpatialEntityComponentDataLocationBD location{
            XR_TYPE_SPATIAL_ENTITY_COMPONENT_DATA_LOCATION_BD};
        location.location = {XR_TYPE_SPACE_LOCATION};
        auto *header = reinterpret_cast<XrSpatialEntityComponentDataBaseHeaderBD *>(&location);
        constexpr XrSpaceLocationFlags valid =
            XR_SPACE_LOCATION_POSITION_VALID_BIT | XR_SPACE_LOCATION_ORIENTATION_VALID_BIT;
        const auto location_result = xrGetSpatialEntityComponentDataBD(snapshot, &info, header);
        if (raw && XR_SUCCEEDED(location_result)) {
            raw->pose = location.location.pose;
            raw->flags = location.location.locationFlags;
        }
        if (XR_FAILED(location_result) || (location.location.locationFlags & valid) != valid) {
            ++skipped; return;
        }
        if (raw) raw->read = SdkMeshTrace::NO_MESH;
        info.componentType = XR_SPATIAL_ENTITY_COMPONENT_TYPE_TRIANGLE_MESH_BD;
        info.next = nullptr;
        XrSpatialEntityComponentDataTriangleMeshBD mesh{
            XR_TYPE_SPATIAL_ENTITY_COMPONENT_DATA_TRIANGLE_MESH_BD};
        header = reinterpret_cast<XrSpatialEntityComponentDataBaseHeaderBD *>(&mesh);
        if (XR_FAILED(xrGetSpatialEntityComponentDataBD(snapshot, &info, header))
                || mesh.vertexCountOutput < 3 || mesh.vertexCountOutput > 65536
                || mesh.indexCountOutput == 0 || mesh.indexCountOutput > 1500000
                || mesh.indexCountOutput % 3 != 0) { ++skipped; return; }
        size_t wire_bytes = size_t(mesh.vertexCountOutput) * 12 + size_t(mesh.indexCountOutput) * 4;
        if (total_bytes + wire_bytes > byte_limit) {
            capacity_limited = true;
            ++skipped;
            return;
        }
        std::vector<XrVector3f> vertices(mesh.vertexCountOutput);
        std::vector<uint16_t> indices(mesh.indexCountOutput);
        mesh.vertexCapacityInput = uint32_t(vertices.size());
        mesh.indexCapacityInput = uint32_t(indices.size());
        mesh.vertices = vertices.data();
        mesh.indices = indices.data();
        if (XR_FAILED(xrGetSpatialEntityComponentDataBD(snapshot, &info, header))
                || mesh.vertexCountOutput < 3 || mesh.vertexCountOutput > vertices.size()
                || !mesh.indexCountOutput || mesh.indexCountOutput > indices.size()
                || mesh.indexCountOutput % 3 != 0) { ++skipped; return; }
        if (raw) {
            raw->read = SdkMeshTrace::RAW_MESH;
            raw->vertices.assign(vertices.begin(), vertices.begin() + mesh.vertexCountOutput);
            raw->indices.assign(indices.begin(), indices.begin() + mesh.indexCountOutput);
        }
        const auto &p = location.location.pose;
        Quaternion q(p.orientation.x, p.orientation.y, p.orientation.z, p.orientation.w);
        Vector3 origin(p.position.x, p.position.y, p.position.z);
        if (!q.is_finite() || !origin.is_finite() || q.length_squared() < 0.5) {
            ++skipped; return;
        }
        Transform3D transform(Basis(q.normalized()), origin);
        PackedVector3Array points;
        points.resize(mesh.vertexCountOutput);
        auto *point = points.ptrw();
        for (uint32_t i = 0; i < mesh.vertexCountOutput; ++i) {
            Vector3 v(vertices[i].x, vertices[i].y, vertices[i].z);
            if (!v.is_finite()) { ++skipped; return; }
            point[i] = transform.xform(v);
        }
        PackedInt32Array triangles;
        triangles.resize(mesh.indexCountOutput);
        auto *triangle = triangles.ptrw();
        for (uint32_t i = 0; i < mesh.indexCountOutput; i += 3) {
            if (indices[i] >= mesh.vertexCountOutput || indices[i + 1] >= mesh.vertexCountOutput
                    || indices[i + 2] >= mesh.vertexCountOutput) { ++skipped; return; }
            // OpenXR CCW -> Godot clockwise front faces.
            triangle[i] = indices[i];
            triangle[i + 1] = indices[i + 2];
            triangle[i + 2] = indices[i + 1];
        }
        const String key = entity_key(entity.uuid);
        if (staging_cache.has(key)) { ++skipped; return; }
        Dictionary chunk;
        if (cache.has(key)) {
            Dictionary prior = cache[key];
            PackedVector3Array old_points = prior["vertices"];
            PackedInt32Array old_triangles = prior["indices"];
            if (points.size() == old_points.size() && triangles.size() == old_triangles.size()
                    && std::memcmp(points.ptr(), old_points.ptr(), points.size() * sizeof(Vector3)) == 0
                    && std::memcmp(triangles.ptr(), old_triangles.ptr(),
                                   triangles.size() * sizeof(int32_t)) == 0) {
                chunk = prior;
            }
        }
        if (chunk.is_empty()) {
            chunk["id"] = key;
            chunk["version"] = revision + 1;
            chunk["state_version"] = 1;
            chunk["frozen"] = false;
            chunk["observed_index_count"] = int64_t(triangles.size());
            chunk["vertices"] = points;
            chunk["indices"] = triangles;
        }
        staging_cache[key] = chunk;
        staging.append(chunk);
        total_indices += mesh.indexCountOutput;
        total_bytes += size_t(mesh.vertexCountOutput) * 12 + size_t(mesh.indexCountOutput) * 4;
    }
    void publish_snapshot() {
        latest = staging;
        cache = staging_cache;
        published_entities = int64_t(entities.size());
        published_triangles = int64_t(total_indices / 3);
        published_skipped = skipped;
        published_capacity_limited = capacity_limited;
        observed_ms = now_ms();
        ++revision;
        UtilityFunctions::print("SWAN_SDK_RAW epoch=", epoch, " revision=", revision,
                " read=", latest.size(), "/", published_entities, " triangles=",
                published_triangles, " skipped=", skipped, " capacity_limited=", capacity_limited);
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("set_enabled", "enabled"), &SwanMesh::set_enabled);
        ClassDB::bind_method(D_METHOD("begin_current_scan", "app_session"), &SwanMesh::begin_current_scan,
                DEFVAL(String()));
        ClassDB::bind_method(D_METHOD("freeze_capture"), &SwanMesh::freeze_capture);
        ClassDB::bind_method(D_METHOD("tick_floor"), &SwanMesh::tick_floor);
        ClassDB::bind_method(D_METHOD("tick", "track_floor"), &SwanMesh::tick, DEFVAL(true));
        ClassDB::bind_method(D_METHOD("get_status"), &SwanMesh::get_status);
        ClassDB::bind_method(D_METHOD("get_snapshot"), &SwanMesh::get_snapshot);
    }

public:
    Dictionary _get_requested_extensions(uint64_t) override {
        Dictionary requests;
        requests[XR_BD_SPATIAL_SENSING_EXTENSION_NAME] = uint64_t(&sensing_enabled);
        requests[XR_BD_SPATIAL_MESH_EXTENSION_NAME] = uint64_t(&mesh_enabled);
        requests[XR_EXT_FUTURE_EXTENSION_NAME] = uint64_t(&future_enabled);
        requests[XR_EXT_LOCAL_FLOOR_EXTENSION_NAME] = uint64_t(&local_floor_enabled);
        return requests;
    }
    void _on_instance_created(uint64_t value) override {
        instance = reinterpret_cast<XrInstance>(value);
        if (!mesh_enabled || !sensing_enabled || !future_enabled) {
            report("Required BD mesh/sensing/future extension unavailable");
            return;
        }
        functions_ready = true;
#define LOAD(name) \
        name = reinterpret_cast<PFN_##name>(get_openxr_api()->get_instance_proc_addr(#name)); \
        functions_ready = functions_ready && name != nullptr;
        LOAD(xrGetSystemProperties)
        LOAD(xrCreateSenseDataProviderBD)
        LOAD(xrStartSenseDataProviderAsyncBD)
        LOAD(xrStartSenseDataProviderCompleteBD)
        LOAD(xrQuerySenseDataAsyncBD)
        LOAD(xrQuerySenseDataCompleteBD)
        LOAD(xrGetQueriedSenseDataBD)
        LOAD(xrGetSpatialEntityComponentDataBD)
        LOAD(xrDestroySenseDataSnapshotBD)
        LOAD(xrStopSenseDataProviderBD)
        LOAD(xrDestroySenseDataProviderBD)
        LOAD(xrPollFutureEXT)
        LOAD(xrCancelFutureEXT)
#undef LOAD
        report(functions_ready ? "BD mesh extension loaded" : "Required function unavailable");
    }
    void _on_session_created(uint64_t value) override {
        session = reinterpret_cast<XrSession>(value);
        auto api = get_openxr_api();
        auto create = reinterpret_cast<PFN_xrCreateReferenceSpace>(
                api->get_instance_proc_addr("xrCreateReferenceSpace"));
        locate_space = reinterpret_cast<PFN_xrLocateSpace>(
                api->get_instance_proc_addr("xrLocateSpace"));
        destroy_space = reinterpret_cast<PFN_xrDestroySpace>(
                api->get_instance_proc_addr("xrDestroySpace"));
        invalidate_floor();
        if (create && locate_space && destroy_space) {
            XrReferenceSpaceCreateInfo info{XR_TYPE_REFERENCE_SPACE_CREATE_INFO};
            info.poseInReferenceSpace.orientation.w = 1.f;
            // Keep both spaces. A runtime can create STAGE while still being unable
            // to locate it until the user has calibrated a play area.
            info.referenceSpaceType = XR_REFERENCE_SPACE_TYPE_STAGE;
            create(session, &info, &stage_floor_space);
            if (local_floor_enabled) {
                info.referenceSpaceType = XR_REFERENCE_SPACE_TYPE_LOCAL_FLOOR_EXT;
                create(session, &info, &local_floor_space);
            }
        }
        if (!functions_ready) return;
        XrSystemSpatialMeshPropertiesBD mesh{XR_TYPE_SYSTEM_SPATIAL_MESH_PROPERTIES_BD};
        XrSystemSpatialSensingPropertiesBD sensing{XR_TYPE_SYSTEM_SPATIAL_SENSING_PROPERTIES_BD};
        sensing.next = &mesh;
        XrSystemProperties properties{XR_TYPE_SYSTEM_PROPERTIES};
        properties.next = &sensing;
        if (!check(xrGetSystemProperties(instance, get_openxr_api()->get_system_id(), &properties),
                   "system properties")) return;
        functions_ready = mesh.supportsSpatialMesh && sensing.supportsSpatialSensing;
        report(functions_ready ? "Scene mesh supported; waiting for permission"
                               : "System reports scene mesh unsupported");
    }
    void _on_state_ready() override { session_running = true; failed = false; }
    void _on_state_stopping() override {
        session_running = false;
        close_provider();
        report("Session stopped");
    }
    void _on_session_destroyed() override {
        close_provider();
        destroy_floor_spaces();
        session = XR_NULL_HANDLE;
        session_running = false;
    }
    void _on_instance_destroyed() override {
        instance = XR_NULL_HANDLE;
        functions_ready = false;
    }
    bool _on_event_polled(const void *pointer) override {
        const auto *event = static_cast<const XrEventDataBuffer *>(pointer);
        if (event->type == XR_TYPE_EVENT_DATA_SENSE_DATA_UPDATED_BD) {
            const auto *update = reinterpret_cast<const XrEventDataSenseDataUpdatedBD *>(event);
            if (update->provider == provider) dirty = true;
            return update->provider == provider;
        }
        if (event->type == XR_TYPE_EVENT_DATA_REFERENCE_SPACE_CHANGE_PENDING) {
            // Never leave measured geometry at the old origin after a recenter.
            const auto *change = reinterpret_cast<const XrEventDataReferenceSpaceChangePending *>(event);
            space_change_time = change->changeTime;
            close_provider();
            invalidate_floor();
            failed = false;
        }
        return false;
    }
    void set_enabled(bool enabled) {
        if (wanted == enabled) return;
        wanted = enabled;
        failed = false;
        if (!enabled) close_provider();
    }
    void begin_current_scan(const String &app_session) {
        // New requests and foreground entries never use an earlier SDK snapshot.
        close_provider();
        trace_app_session = app_session;
        failed = false;
        UtilityFunctions::print("SWAN_CURRENT_SCAN_STARTED epoch=", epoch);
    }
    void freeze_capture() {
        // Preserve the accepted SDK snapshot and coordinate identity for both
        // rendering and upload. Only recenter/exit begins a fresh epoch.
        stop_provider();
        UtilityFunctions::print("SWAN_SDK_CAPTURE_STOPPED epoch=", epoch, " revision=", revision);
    }
    bool locate_floor(XrSpace space, const char *source, XrSpace base, XrTime time) {
        if (!space) return false;
        XrSpaceLocation location{XR_TYPE_SPACE_LOCATION};
        if (XR_SUCCEEDED(locate_space(space, base, time, &location))
                && (location.locationFlags & XR_SPACE_LOCATION_POSITION_VALID_BIT)
                && std::isfinite(location.pose.position.y)
                && std::abs(location.pose.position.y) < 8.f) {
            floor_y = location.pose.position.y;
            floor_ready = true;
            floor_source = source;
            UtilityFunctions::print("SWAN_XR_FLOOR epoch=", epoch, " y=", floor_y,
                    " source=", floor_source);
            return true;
        }
        return false;
    }
    void update_floor() {
        if (floor_ready || (!stage_floor_space && !local_floor_space) || !locate_space) return;
        auto now = now_ms();
        if (last_floor_query && now - last_floor_query < 300) return;
        last_floor_query = now;
        auto api = get_openxr_api();
        auto base = reinterpret_cast<XrSpace>(api->get_play_space());
        auto time = api->get_predicted_display_time();
        if (!base || time <= 0) return;
        if (locate_floor(stage_floor_space, "openxr_stage", base, time)) return;
        locate_floor(local_floor_space, "openxr_local_floor", base, time);
    }
    void tick_floor() {
        if (!session_running) return;
        if (space_change_time) {
            if (get_openxr_api()->get_predicted_display_time() <= space_change_time) return;
            space_change_time = 0;
        }
        update_floor();
    }
    void tick(bool track_floor) {
        if (sdk_trace.expired(now_ms())) finish_sdk_trace();
        if (track_floor) tick_floor();
        if (!wanted || !session_running || !functions_ready || failed) return;
        if (!provider) { start_provider(); return; }
        if (start_future) {
            if (!poll(start_future)) return;
            XrFutureCompletionEXT completion{XR_TYPE_FUTURE_COMPLETION_EXT};
            XrResult result = xrStartSenseDataProviderCompleteBD(session, start_future, &completion);
            start_future = 0;
            if (!check(result, "start complete") || !check(completion.futureResult, "start result")) return;
            running = true;
            report("Provider running");
        }
        if (query_future) {
            if (!poll(query_future)) return;
            XrSenseDataQueryCompletionBD completion{XR_TYPE_SENSE_DATA_QUERY_COMPLETION_BD};
            XrResult result = xrQuerySenseDataCompleteBD(provider, query_future, &completion);
            query_future = 0;
            if (!check(result, "query complete") || !check(completion.futureResult, "query result")) return;
            snapshot = completion.snapshot;
            if (!snapshot || !list_entities()) { release_snapshot(); return; }
        }
        if (snapshot) {
            uint64_t deadline = now_ms() + 4;
            int count = 0;
            while (cursor < entities.size()) {
                read_entity(cursor++);
                if (++count >= 6 || now_ms() >= deadline) return;
            }
            if (sdk_trace && !sdk_trace.append(trace_query_ms, trace_query_time, trace_received_ms,
                        trace_received_time, trace_view, trace_entities)) {
                UtilityFunctions::print("SWAN_SDK_TRACE stopped epoch=", epoch, " batches=", sdk_trace.count());
                finish_sdk_trace();
            }
            publish_snapshot();
            report("Raw SDK mesh active");
            release_snapshot();
        }
        uint64_t elapsed = now_ms() - last_query_ms;
        // Event-driven SDK capture; fallback only recovers missed notifications.
        if (running && !query_future && (dirty || elapsed >= 5000)) {
            XrSenseDataQueryInfoBD info{XR_TYPE_SENSE_DATA_QUERY_INFO_BD};
            if (sdk_trace) {
                trace_query_ms = now_ms();
                trace_query_time = get_openxr_api()->get_predicted_display_time();
            }
            dirty = false;
            last_query_ms = now_ms();
            check(xrQuerySenseDataAsyncBD(provider, &info, &query_future), "query async");
        }
    }
    Dictionary get_status() const {
        Dictionary data;
        data["message"] = status;
        data["supported"] = functions_ready;
        data["running"] = running;
        data["failed"] = failed;
        data["revision"] = revision;
        data["epoch"] = epoch;
        data["chunks"] = latest.size();
        data["entities"] = published_entities;
        data["triangles"] = published_triangles;
        data["skipped"] = published_skipped;
        data["input_complete"] = observed_ms != 0 && published_skipped == 0;
        data["map_capacity_limited"] = published_capacity_limited;
        data["observed_ms"] = observed_ms;
        data["floor_supported"] = stage_floor_space || local_floor_space;
        data["floor_ready"] = floor_ready;
        data["floor_y"] = floor_y;
        data["floor_source"] = floor_ready ? floor_source : "unavailable";
        return data;
    }
    Array get_snapshot() const { return latest; }
};

static void initialize(ModuleInitializationLevel level) {
#if defined(__ANDROID__)
    static SwanMesh *extension = nullptr;
    if (level == MODULE_INITIALIZATION_LEVEL_CORE) {
        GDREGISTER_CLASS(SwanMesh);
        extension = memnew(SwanMesh);
        extension->register_extension_wrapper();
    }
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE && extension) {
        Engine::get_singleton()->register_singleton("SwanMesh", extension);
    }
#endif
}
static void terminate(ModuleInitializationLevel level) {
#if defined(__ANDROID__)
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE &&
            Engine::get_singleton()->has_singleton("SwanMesh")) {
        Engine::get_singleton()->unregister_singleton("SwanMesh");
        // OpenXRAPI owns registered wrappers and destroys them at shutdown.
    }
#endif
}
extern "C" GDExtensionBool GDE_EXPORT swan_mesh_init(
        GDExtensionInterfaceGetProcAddress address, GDExtensionClassLibraryPtr library,
        GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(address, library, initialization);
    init.register_initializer(initialize);
    init.register_terminator(terminate);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_CORE);
    return init.init();
}
