// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Build like test_translator_tag.m. Use an isolated simulated Firefox cache,
// never the one in the current account's Darwin user cache.
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <unistd.h>
static const char *testCache;
static size_t fixtureConfstr(int key, char *dst, size_t size) {
    if (key != _CS_DARWIN_USER_CACHE_DIR || !testCache) return 0;
    return strlcpy(dst, testCache, size) + 1;
}
static int fixtureExe(char *dst, uint32_t *size) {
    const char *path = "/Applications/Firefox.app/Contents/MacOS/gpu-helper.app/Contents/MacOS/Firefox GPU Helper";
    return strlcpy(dst, path, *size) >= *size ? -1 : 0;
}
#define confstr fixtureConfstr
#define _NSGetExecutablePath fixtureExe
#include "../../src/metal-plugin/nvmtl_firefox.h"
#undef _NSGetExecutablePath
#undef confstr
#import "../../src/metal-plugin/NVMTLDevice.m"
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static int checkWrites(NSString *air, NSString *spv) {
    NSString *source = [air stringByAppendingPathComponent:@"sample.ll"];
    NSString *record = [spv stringByAppendingPathComponent:@"shader.spv"];
    CHECK(nvmtl_shader_text_write(@"abc", source));
    CHECK([[NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:NULL] isEqual:@"abc"]);
    NSData *a = [@"first" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *b = [NSMutableData dataWithLength:1024 * 128];
    CHECK(nvmtl_shader_cache_write(a, record, NULL));
    CHECK(!nvmtl_firefox_publish(b, spv, @"../sample.ll", NULL));
    CHECK(!nvmtl_shader_cache_write(nil, record, NULL));
    CHECK([[NSData dataWithContentsOfFile:record] isEqual:a]);
    dispatch_apply(32, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(size_t i) {
        @autoreleasepool {
            if (!nvmtl_shader_cache_write(i % 2 ? a : b, record, NULL)) abort();
            NSData *d = [NSData dataWithContentsOfFile:record];
            if (![d isEqual:a] && ![d isEqual:b]) abort();
        }
    });
    struct stat st;
    CHECK(!lstat(record.fileSystemRepresentation, &st) && !(st.st_mode & 0077));
    NSString *blocked = [spv stringByAppendingPathComponent:@"blocked"];
    CHECK(!mkdir(blocked.fileSystemRepresentation, 0700));
    NSError *error = nil;
    CHECK(!nvmtl_shader_cache_write(b, blocked, &error) && error);
    CHECK(!rmdir(blocked.fileSystemRepresentation));
    CHECK([NSFileManager.defaultManager contentsOfDirectoryAtPath:spv error:NULL].count == 1);
    return 0;
}

static int exercise(NSString *base, BOOL override, BOOL restricted) {
    CHECK(nvmtl_firefox_gpu());
    CHECK(!nvmtl_firefox_binary(NULL));
    CHECK(!nvmtl_firefox_binary("Firefox GPU Helper"));
    CHECK(!nvmtl_firefox_binary("/Applications/Firefox.app/Contents/MacOS/firefox"));
    CHECK(!nvmtl_firefox_binary("/Applications/Firefox.app/Contents/MacOS/gpu-helper.app/Contents/MacOS/Firefox GPU Helper Test"));
    CHECK(!nvmtl_firefox_binary("/Applications/Other.app/Contents/MacOS/gpu-helper.app/Contents/MacOS/Firefox GPU Helper"));
    CHECK(!nvmtl_firefox_binary("/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer"));
    NSString *bundle = [base stringByAppendingPathComponent:@"org.mozilla.firefox-gpu-helper"];
    NSString *root = [bundle stringByAppendingPathComponent:@"nvmtl"];
    NSString *air = [root stringByAppendingPathComponent:@"aircache"];
    CHECK(!nvmtl_firefox_cache_at(nil) && !nvmtl_firefox_cache_at(@"relative"));
    CHECK(!nvmtl_firefox_cache_at(base));
    CHECK(mkdir(bundle.fileSystemRepresentation, 0700) == 0);
    // The Firefox-style profile denies symlinks outright. Exercise link
    // rejection and permission changes separately in the unrestricted run.
    if (!restricted) {
        CHECK(symlink(base.fileSystemRepresentation, root.fileSystemRepresentation) == 0);
        CHECK(!nvmtl_firefox_cache_at(base));
        CHECK(unlink(root.fileSystemRepresentation) == 0);
    }
    CHECK(mkdir(root.fileSystemRepresentation, 0700) == 0);
    if (!restricted) {
        CHECK(chmod(root.fileSystemRepresentation, 0777) == 0);
        CHECK(!nvmtl_firefox_cache_at(base));
        CHECK(chmod(root.fileSystemRepresentation, 0700) == 0);
        CHECK(symlink(base.fileSystemRepresentation, air.fileSystemRepresentation) == 0);
        CHECK(!nvmtl_firefox_cache_at(base));
        CHECK(unlink(air.fileSystemRepresentation) == 0);
    }
    testCache = base.fileSystemRepresentation;
    unsetenv("NVMTL_AIRCACHE"); unsetenv("MESA_SHADER_CACHE_DIR");
    unsetenv("XDG_CACHE_HOME"); unsetenv("MESA_GLSL_CACHE_DIR");
    unsetenv("NVMTL_NO_MESA_CACHE_DIR");
    if (override) {
        CHECK(setenv("NVMTL_AIRCACHE", "/explicit/air", 1) == 0);
        CHECK(setenv("MESA_SHADER_CACHE_DIR", "/explicit/mesa", 1) == 0);
        nvmtl_prepare_mesa_cache();
        CHECK([nvmtl_aircache_dir() isEqual:@"/explicit/air"]);
        CHECK(!strcmp(getenv("MESA_SHADER_CACHE_DIR"), "/explicit/mesa"));
        CHECK(access(air.fileSystemRepresentation, F_OK) != 0);
    } else {
        nvmtl_prepare_mesa_cache();
        CHECK([nvmtl_aircache_dir() isEqual:air]);
        CHECK([nvmtl_spvcache_dir() isEqual:[root stringByAppendingPathComponent:@"spvcache"]]);
        CHECK(getenv("MESA_SHADER_CACHE_DIR") &&
              [@(getenv("MESA_SHADER_CACHE_DIR")) isEqual:[root stringByAppendingPathComponent:@"mesa"]]);
        CHECK(nvmtl_use_app_render_cache(4096));
        CHECK(!nvmtl_use_app_render_cache(15));
        CHECK(nvmtl_dir_writable(nvmtl_spvcache_dir()));
        CHECK(checkWrites(air, nvmtl_spvcache_dir()) == 0);
    }
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        // A restricted test may permit writes under just this scratch parent.
        BOOL restricted = argc == 3 && !strcmp(argv[1], "restricted");
        NSString *scratch = restricted ? @(argv[2]) : NSTemporaryDirectory();
        NSString *base = [scratch stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        CHECK(mkdir(base.fileSystemRepresentation, 0700) == 0);
        int status = exercise(base, argc > 1 && !strcmp(argv[1], "override"), restricted);
        CHECK([NSFileManager.defaultManager removeItemAtPath:base error:nil]);
        if (!status) puts("PASS Firefox GPU cache isolation, overrides and storage");
        return status;
    }
}
