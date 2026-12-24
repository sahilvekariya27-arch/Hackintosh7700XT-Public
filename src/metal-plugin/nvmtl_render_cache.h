// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once
#include <mach-o/dyld.h>

// Keep forced-safe translations separate from calls that need the original
// alignment report. These mode values are private to the process memo.
enum {
    NVMTL_SAFE_RENDER = 0x100,
    NVMTL_SAFE_ICON_COMPUTE = 0x200,
    NVMTL_APP_RENDER = 0x300,
    NVMTL_APP_MIN_SHADER = 1024,
    NVMTL_WS_MAX_SHADER = 16 * 1024 * 1024
};

// Match the executable in a desktop app, not a service inside its bundle.
// Keep the login session, compositor and existing per-service rules separate.
static BOOL nvmtl_desktop_executable(const char *path) {
    if (!path || *path != '/') return NO;
    if (!strncmp(path, "/System/Library/", sizeof "/System/Library/" - 1))
        return !strcmp(path, "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder");
    const char *suffix = ".app/Contents/MacOS/";
    const char *name = strstr(path, suffix);
    if (!name) return NO;
    name += strlen(suffix);
    return *name && !strchr(name, '/');
}

static BOOL nvmtl_use_app_render_cache(size_t size) {
    if (size < NVMTL_APP_MIN_SHADER || size > NVMTL_WS_MAX_SHADER || size % 4) return NO;
    static dispatch_once_t once;
    static BOOL desktop;
    dispatch_once(&once, ^{
        char path[PATH_MAX];
        uint32_t len = sizeof path;
        desktop = !getenv("NVMTL_APP_LOWER_OFF") && !getenv("NVMTL_SPVCACHE_OFF") &&
                  (nvmtl_firefox_gpu() || (!_NSGetExecutablePath(path, &len) && nvmtl_desktop_executable(path)));
    });
    return desktop && geteuid() >= 501 && getuid() == geteuid() && !issetugid();
}

static BOOL nvmtl_use_guarded_render_cache(const char *process, size_t size) {
    if (!process || size > NVMTL_WS_MAX_SHADER) return NO;
    // Widget rendering builds many small RenderBox shaders in the first
    // frame. Reuse the checked output even for these smaller modules.
    if (!strcmp(process, "NotificationCenter"))
        return size >= 20 && size % 4 == 0 && !getenv("NVMTL_NC_LOWER_OFF");
    // A cold Dock requests many icons during login. Reuse the small guarded
    // shader translations even when the icon images have expired.
    if (!strcmp(process, "iconservicesagent"))
        return size >= 20 && size % 4 == 0 && !getenv("NVMTL_ICON_LOWER_OFF");
    return size >= 128 * 1024 && !strcmp(process, "WindowServer") && !getenv("NVMTL_WS_LOWER_OFF");
}

// IconServices builds short-lived Core Image pipelines while other requests
// wait for the same renderer. Use the always-safe variant directly, including
// on the first build. Other compute clients still need their binding masks.
static BOOL nvmtl_use_guarded_icon_compute(const char *process, size_t size) {
    return process && !strcmp(process, "iconservicesagent") &&
           nvmtl_use_guarded_render_cache(process, size) && !getenv("NVMTL_SPVCACHE_OFF");
}

// Cache the translator's guarded output, before the physical bounds and
// descriptor checks. Use the existing size-limited SPIR-V directory.
static NSString *nvmtl_ws_lower_path(NSData *input, uint32_t flags, uint8_t key[32]) {
    if (getenv("NVMTL_SPVCACHE_OFF") || getenv("NVMTL_NO_AIR_ALIGN") ||
        getenv("NVMTL_NO_WIDE_WORD_LOAD") || getenv("NVMTL_NO_COPYMEM") ||
        getenv("NVMTL_COPYMEM_DUMP") || strncmp(gXlateTag, "sha256-", 7) ||
        input.length > NVMTL_WS_MAX_SHADER || !nvmtl_is_spirv(input)) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    CC_SHA256_Update(&ctx, gXlateTag, (CC_LONG)strlen(gXlateTag));
    CC_SHA256_Update(&ctx, &flags, sizeof flags);
    CC_SHA256_Update(&ctx, input.bytes, (CC_LONG)input.length);
    CC_SHA256_Final(key, &ctx);
    NSString *path = nvmtl_spvcache_path_digest(key, @"wsrender1");
    struct stat st;
    if (!path || lstat(path.stringByDeletingLastPathComponent.fileSystemRepresentation, &st) ||
        !S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & 0022)) return nil;
    return path;
}

static void nvmtl_ws_lower_digest(const uint8_t key[32], const void *bytes, size_t size, uint8_t digest[32]) {
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    CC_SHA256_Update(&ctx, key, CC_SHA256_DIGEST_LENGTH);
    CC_SHA256_Update(&ctx, bytes, (CC_LONG)size);
    CC_SHA256_Final(digest, &ctx);
}

static NSData *nvmtl_ws_lower_read(NSString *path, const uint8_t key[32]) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return nil;
    struct stat st;
    uint8_t stored[CC_SHA256_DIGEST_LENGTH], actual[CC_SHA256_DIGEST_LENGTH];
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_uid != geteuid() ||
        st.st_nlink != 1 || (st.st_mode & 0022) || st.st_size < (off_t)sizeof stored + 20 ||
        st.st_size > (off_t)sizeof stored + NVMTL_WS_MAX_SHADER || st.st_size % 4 ||
        read(fd, stored, sizeof stored) != sizeof stored) {
        close(fd);
        return nil;
    }
    size_t size = (size_t)st.st_size - sizeof stored;
    NSMutableData *payload = [NSMutableData dataWithLength:size];
    ssize_t n = read(fd, payload.mutableBytes, size);
    close(fd);
    if (n != (ssize_t)size || !nvmtl_is_spirv(payload)) return nil;
    nvmtl_ws_lower_digest(key, payload.bytes, size, actual);
    if (memcmp(stored, actual, sizeof actual)) return nil;
    nvmtl_cache_touch(path.fileSystemRepresentation);
    return payload;
}

static void nvmtl_ws_lower_store(NSString *path, const uint8_t key[32], const void *bytes, size_t size) {
    if (size < 20 || size > NVMTL_WS_MAX_SHADER || size % 4) return;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    nvmtl_ws_lower_digest(key, bytes, size, digest);
    NSMutableData *record = [NSMutableData dataWithBytes:digest length:sizeof digest];
    [record appendBytes:bytes length:size];
    if (nvmtl_shader_cache_write(record, path, NULL))
        atomic_fetch_add_explicit(&gSpvAdded, record.length, memory_order_relaxed);
}
