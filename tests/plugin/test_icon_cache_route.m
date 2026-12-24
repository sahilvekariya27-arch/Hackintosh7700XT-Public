// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Build as for test_translator_tag.m. Run in separate processes with no
// argument, then with "fallback", "other" and "override" respectively.
#import <Foundation/Foundation.h>
#include <pwd.h>
#include <sys/time.h>
#include <unistd.h>

static NSString *privateDir, *home;
static int pwLookups, touches, globalLogs;
static struct passwd *fixturePassword(uid_t uid) {
    static struct passwd pw;
    pwLookups++;
    pw.pw_dir = (char *)home.fileSystemRepresentation;
    return &pw;
}
static int fixtureTimes(const char *path, const struct timeval *times) {
    touches++;
    return 0;
}
static FILE *fixtureOpen(const char *path, const char *mode) {
    if (!strcmp(path, "/tmp/nvmtl.log")) { globalLogs++; return NULL; }
    return fopen(path, mode);
}
#define NVMTL_AIRCACHE_DIR "/dev/null/no-system-cache"
#define NSSearchPathForDirectoriesInDomains(...) (@[privateDir])
#define getpwuid fixturePassword
#define utimes fixtureTimes
#define fopen fixtureOpen
#import "../../src/metal-plugin/NVMTLDevice.m"
#undef fopen
#undef utimes
#undef getpwuid
#undef NSSearchPathForDirectoriesInDomains

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)
int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(getuid() == geteuid() && geteuid() >= 501);
        NSString *mode = argc > 1 ? @(argv[1]) : @"agent";
        BOOL other = [mode isEqual:@"other"], fallback = [mode isEqual:@"fallback"];
        BOOL custom = [mode isEqual:@"override"];
        CHECK(other || fallback || custom || [mode isEqual:@"agent"]);
        if (!other) setprogname("iconservicesagent");
        char root[] = "/tmp/nvmtl-icon-cache.XXXXXX";
        CHECK(mkdtemp(root));
        home = @(root);
        @try {
            privateDir = fallback ? @"/dev/null" : [home stringByAppendingPathComponent:@"private"];
            NSString *ordinary = [home stringByAppendingPathComponent:@"Library/Caches"];
            NSString *expected = [(other || fallback ? ordinary : privateDir) stringByAppendingPathComponent:@"nvmtl/aircache"];
            unsetenv("NVMTL_AIRCACHE");
            unsetenv("NVMTL_LOG_PATH");
            CHECK(!setenv("TMPDIR", root, 1));
            if (custom) {
                expected = [home stringByAppendingPathComponent:@"custom"];
                CHECK(!setenv("NVMTL_AIRCACHE", expected.fileSystemRepresentation, 1));
                CHECK(!setenv("NVMTL_LOG_PATH", "/dev/null", 1));
            }
            CHECK([nvmtl_aircache_dir() isEqual:expected]);
            CHECK(pwLookups == (other || fallback));
            nvmtl_cache_touch("unused");
            CHECK(touches == (other || custom));
            NSString *log = custom ? @"/dev/null" : [home stringByAppendingPathComponent:@"nvmtl.log"];
            CHECK(!strcmp(nvmtl_log_path(), log.fileSystemRepresentation));
            CHECK(globalLogs == other);
            printf("PASS icon cache routing (%s)\n", mode.UTF8String);
        } @finally {
            [NSFileManager.defaultManager removeItemAtPath:home error:NULL];
        }
        return 0;
    }
}
