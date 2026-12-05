#pragma once

#include <openxr/openxr.h>
#include <array>
#include <cstdint>
#include <cstdio>
#include <vector>

// Diagnostic only. Do not send these bytes to the live mesh pipeline.
class SdkMeshTrace {
public:
    enum Read : uint32_t { NOT_READ, NO_POSE, NO_MESH, RAW_MESH };
    struct Entity {
        std::array<uint8_t, 16> uuid{};
        int64_t updated = 0;
        uint64_t flags = 0;
        XrPosef pose{};
        Read read = NOT_READ;
        std::vector<XrVector3f> vertices;
        std::vector<uint16_t> indices;
    };

    static_assert(sizeof(XrVector3f) == 12 && sizeof(XrQuaternionf) == 16);
    static constexpr uint64_t max_age_ms = 90000;
    static constexpr uint64_t max_bytes = 64 * 1024 * 1024;
    static constexpr uint32_t max_batches = 120;

    ~SdkMeshTrace() { close(); }
    explicit operator bool() const { return file != nullptr; }
    uint32_t count() const { return batches; }
    bool expired(uint64_t now) const { return file && now - started >= max_age_ms; }

    bool open(const char *path, const std::array<char, 32> &session, uint64_t epoch,
              uint64_t started_ms, uint64_t unix_ms) {
        if (file) return false;
        file = std::fopen(path, "wbx");
        if (!file) return false;
        started = started_ms;
        batches = 0;
        bytes = 8 + session.size() + 3 * sizeof(uint64_t);
        if (write("SWSDK001", 8) && put(session) && put(epoch)
                && put(started_ms) && put(unix_ms) && std::fflush(file) == 0) return true;
        discard();
        return false;
    }

    bool close() {
        if (!file) return true;
        bool ended = put(uint32_t(0));
        return discard() && ended;
    }

    bool append(uint64_t query_ms, XrTime query_time, uint64_t received_ms, XrTime received_time,
                const XrSpaceLocation &view, const std::vector<Entity> &entities) {
        if (!file) return false;
        uint64_t size = 72;
        for (const auto &e : entities) {
            size += 72 + e.vertices.size() * sizeof(XrVector3f) + e.indices.size() * sizeof(uint16_t);
        }
        if (expired(received_ms) || bytes + size + 8 > max_bytes || batches >= max_batches) {
            close();
            return false;
        }
        bool ok = put(uint32_t(size)) && put(query_ms) && put(query_time) && put(received_ms)
                && put(received_time) && put(view.locationFlags) && pose(view.pose)
                && put(uint32_t(entities.size()));
        for (const auto &e : entities) {
            ok = ok && put(e.uuid) && put(e.updated) && put(e.flags) && pose(e.pose)
                    && put(uint32_t(e.read)) && put(uint32_t(e.vertices.size()))
                    && put(uint32_t(e.indices.size()))
                    && write(e.vertices.data(), e.vertices.size() * sizeof(XrVector3f))
                    && write(e.indices.data(), e.indices.size() * sizeof(uint16_t));
        }
        if (!ok || std::fflush(file) != 0) {
            discard();
            return false;
        }
        ++batches;
        bytes += size + sizeof(uint32_t);
        return true;
    }

private:
    FILE *file = nullptr;
    uint64_t started = 0, bytes = 0;
    uint32_t batches = 0;

    bool discard() {
        auto *old = file;
        file = nullptr;
        return std::fclose(old) == 0;
    }
    bool write(const void *data, size_t size) {
        return !size || std::fwrite(data, 1, size, file) == size;
    }
    template<class T> bool put(const T &part) { return write(&part, sizeof(part)); }
    bool pose(const XrPosef &p) { return put(p.position) && put(p.orientation); }
};
