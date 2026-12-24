// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once
#include <mach-o/dyld.h>
#include <sys/stat.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Only the macOS Firefox GPU executable. Do not apply browser policy to
// content processes, WindowServer, or other nested app bundles.
static BOOL nvmtl_firefox_binary(const char *path) {
    static const char suffix[] = "/Firefox.app/Contents/MacOS/gpu-helper.app/Contents/MacOS/Firefox GPU Helper";
    if (!path || path[0] != '/') return NO;
    const size_t n = strlen(path);
    return n >= sizeof suffix - 1 && !strcmp(path + n - (sizeof suffix - 1), suffix);
}

static BOOL nvmtl_firefox_gpu(void) {
    static dispatch_once_t once;
    static BOOL match;
    dispatch_once(&once, ^{
        char path[PATH_MAX];
        uint32_t size = sizeof path;
        match = !_NSGetExecutablePath(path, &size) && nvmtl_firefox_binary(path);
    });
    return match && geteuid() >= 501 && geteuid() == getuid() && !issetugid();
}

// Firefox grants the GPU process a per-user cache named after the bundle
// identifier. Do not use the display name or reach into the Firefox profile.
static BOOL nvmtl_firefox_dir_ok(NSString *path) {
    struct stat st;
    return path.length && !lstat(path.fileSystemRepresentation, &st) &&
           S_ISDIR(st.st_mode) && st.st_uid == geteuid() && !(st.st_mode & 0022);
}

static NSString *nvmtl_firefox_subdir(NSString *base, NSString *leaf) {
    if (!base) return nil;
    NSString *dir = [base stringByAppendingPathComponent:leaf];
    if (mkdir(dir.fileSystemRepresentation, 0700) && errno != EEXIST) return nil;
    return nvmtl_firefox_dir_ok(dir) ? dir : nil;
}

static NSString *nvmtl_firefox_cache_at(NSString *base) {
    if (!base.isAbsolutePath) return nil;
    NSString *bundle = [base stringByAppendingPathComponent:@"org.mozilla.firefox-gpu-helper"];
    if (!nvmtl_firefox_dir_ok(bundle)) return nil;
    NSString *dir = nvmtl_firefox_subdir(bundle, @"nvmtl");
    if (!nvmtl_firefox_subdir(dir, @"aircache") || !nvmtl_firefox_subdir(dir, @"spvcache")) return nil;
    return dir;
}

static NSString *nvmtl_firefox_cache(void) {
    if (!nvmtl_firefox_gpu()) return nil;
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char base[PATH_MAX];
        size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, base, sizeof base);
        if (n && n <= sizeof base) dir = nvmtl_firefox_cache_at(@(base));
    });
    return dir;
}

// Foundation's atomic writer can require a replacement directory outside
// the browser's writable cache. Keep the temporary file and the rename in
// the same validated directory. A failed store must leave the old entry intact.
static BOOL nvmtl_firefox_publish(NSData *data, NSString *dir, NSString *leaf, NSError **error) {
    if (!data || !leaf.length || [leaf isEqual:@"."] || [leaf isEqual:@".."] ||
        [leaf containsString:@"/"]) return NO;
    int parent = open(dir.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int failure = parent < 0 ? errno : 0;
    struct stat st;
    if (!failure && fstat(parent, &st)) failure = errno;
    if (!failure && (st.st_uid != geteuid() || (st.st_mode & 0022))) failure = EACCES;
    if (!failure) {
        char tmp[48];
        snprintf(tmp, sizeof tmp, ".nvmtl-%08x%08x", arc4random(), arc4random());
        int fd = openat(parent, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) failure = errno;
        else {
            const uint8_t *p = data.bytes;
            size_t left = data.length;
            while (left) {
                ssize_t n = write(fd, p, left);
                if (n < 0 && errno == EINTR) continue;
                if (n <= 0) { failure = n ? errno : EIO; break; }
                p += n;
                left -= n;
            }
            if (close(fd) && !failure) failure = errno;
            if (!failure && renameat(parent, tmp, parent, leaf.fileSystemRepresentation)) failure = errno;
            if (failure) unlinkat(parent, tmp, 0);
        }
    }
    if (parent >= 0) close(parent);
    if (failure && error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:failure userInfo:nil];
    return !failure;
}

static BOOL nvmtl_shader_cache_write(NSData *data, NSString *path, NSError **error) {
    if (!path.length || !data) return NO;
    if (nvmtl_firefox_gpu() && !getenv("NVMTL_AIRCACHE")) {
        NSString *base = nvmtl_firefox_cache();
        NSString *dir = path.stringByDeletingLastPathComponent;
        if ([dir.stringByDeletingLastPathComponent isEqual:base] &&
            ([dir.lastPathComponent isEqual:@"aircache"] || [dir.lastPathComponent isEqual:@"spvcache"]))
            return nvmtl_firefox_publish(data, dir, path.lastPathComponent, error);
    }
    return [data writeToFile:path options:NSDataWritingAtomic error:error];
}

static BOOL nvmtl_shader_text_write(NSString *text, NSString *path) {
    if (!nvmtl_firefox_gpu()) return [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return nvmtl_shader_cache_write([text dataUsingEncoding:NSUTF8StringEncoding], path, NULL);
}
