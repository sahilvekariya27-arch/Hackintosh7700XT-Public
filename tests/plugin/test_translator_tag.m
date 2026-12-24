// Run as a desktop user from the repo root on macOS.
// xcrun clang -O2 -fobjc-arc -I deps/mesa/include tests/plugin/test_translator_tag.m \
//   -framework Foundation -framework Metal -framework IOSurface -framework IOKit \
//   -framework CoreFoundation -o /tmp/test_translator_tag && /tmp/test_translator_tag
// Include the plugin's normal translation unit to exercise its private cache code.
#import "../../src/metal-plugin/NVMTLDevice.m"

static NSString *readTag(NSString *file) {
    char tag[80];
    nvmtl_translator_cache_tag(file.fileSystemRepresentation, tag, sizeof tag);
    return @(tag);
}

static NSString *fullTag(NSData *data) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *tag = [NSMutableString stringWithString:@"sha256-"];
    for (size_t i = 0; i < sizeof digest; ++i) [tag appendFormat:@"%02x", digest[i]];
    return tag;
}

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #expr); return 1; } } while (0)

static int checkWritableCache(NSString *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    CHECK(!nvmtl_dir_writable(nil) && !nvmtl_dir_writable(@""));
    NSString *own = nvmtl_process_cache(dir, @"nvmtl/aircache");
    CHECK([own isEqual:[[dir stringByAppendingPathComponent:@(getprogname())]
                              stringByAppendingPathComponent:@"nvmtl/aircache"]]);
    CHECK(nvmtl_dir_writable(own));
    NSString *sentinel = [own stringByAppendingPathComponent:[NSString stringWithFormat:@".probe-%d", getpid()]];
    NSData *saved = [@"keep" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([saved writeToFile:sentinel atomically:YES]);
    CHECK(!nvmtl_dir_writable(sentinel));
    CHECK(chmod(own.fileSystemRepresentation, 0500) == 0);
    BOOL accepted = nvmtl_dir_writable(own);
    CHECK(chmod(own.fileSystemRepresentation, 0700) == 0);
    CHECK(!accepted && nvmtl_dir_writable(own));
    CHECK([[NSData dataWithContentsOfFile:sentinel] isEqual:saved]);
    CHECK([fm contentsOfDirectoryAtPath:own error:nil].count == 1);
    puts("PASS cache creation, denied writes, per-process location and probe cleanup");
    return 0;
}

static int checkMesaCache(NSString *dir) {
    const char *key = "MESA_SHADER_CACHE_DIR";
    const char *stale = "/var/folders/zz/nvmtl-missing-user/C/nvmtl-mesa";
    CHECK(nvmtl_mesa_auto_path(stale));
    CHECK(nvmtl_mesa_auto_path("/private/var/folders/ab/user/C/nvmtl-mesa"));
    CHECK(!nvmtl_mesa_auto_path("/tmp/C/nvmtl-mesa"));
    CHECK(!nvmtl_mesa_auto_path("/var/folders/zz/user/C/nvmtl-mesa/custom"));
    CHECK(!nvmtl_mesa_auto_path("/var/folders/zz/user/C/nvmtl-mesa-other"));
    CHECK(nvmtl_mesa_dir_ok(dir.fileSystemRepresentation));
    CHECK(!nvmtl_mesa_dir_ok("/dev/null"));
    CHECK(!nvmtl_mesa_dir_ok(stale));

    // These changes are local to this test process. Leave HOME alone.
    CHECK(setenv(key, stale, 1) == 0);
    CHECK(setenv("NVMTL_NO_MESA_CACHE_DIR", "1", 1) == 0);
    nvmtl_prepare_mesa_cache();
    CHECK(getenv(key) && !strcmp(getenv(key), stale));
    unsetenv("NVMTL_NO_MESA_CACHE_DIR");
    CHECK(setenv("XDG_CACHE_HOME", dir.fileSystemRepresentation, 1) == 0);
    nvmtl_prepare_mesa_cache();
    CHECK(!getenv(key) && !strcmp(getenv("XDG_CACHE_HOME"), dir.fileSystemRepresentation));
    unsetenv("XDG_CACHE_HOME");
    unsetenv("MESA_GLSL_CACHE_DIR");
    CHECK(setenv(key, stale, 1) == 0);
    nvmtl_prepare_mesa_cache();
    CHECK(!getenv(key) && nvmtl_mesa_dir_ok(getenv("HOME")));

    NSString *custom = [dir stringByAppendingPathComponent:@"custom/C/nvmtl-mesa"];
    CHECK(setenv(key, custom.fileSystemRepresentation, 1) == 0);
    nvmtl_prepare_mesa_cache();
    CHECK(getenv(key) && !strcmp(getenv(key), custom.fileSystemRepresentation));
    CHECK(![NSFileManager.defaultManager fileExistsAtPath:custom]);
    unsetenv(key);
    puts("PASS Mesa login cache recovery, XDG, custom paths and opt-out");
    return 0;
}

static int checkCompositorTranslator(NSString *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *main = [dir stringByAppendingPathComponent:@"libnvmtl_translate.dylib"];
    NSString *pin = [dir stringByAppendingPathComponent:@"libnvmtl_windowserver.dylib"];
    CHECK(!nvmtl_ws_translator(main, "WindowServer"));
    CHECK(!nvmtl_ws_translator(nil, "WindowServer"));
    CHECK([@"invalid" writeToFile:pin atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    CHECK(!nvmtl_ws_translator(main, "WindowServer"));
    CHECK([fm removeItemAtPath:pin error:NULL]);
    const char *fixture = getenv("TEST_WS_TRANSLATOR");
    if (fixture && *fixture) {
        CHECK([fm createSymbolicLinkAtPath:pin withDestinationPath:@(fixture) error:NULL]);
        CHECK(!nvmtl_ws_translator(main, "WindowServer"));
        CHECK([fm removeItemAtPath:pin error:NULL]);
        CHECK([fm copyItemAtPath:@(fixture) toPath:pin error:NULL]);
        CHECK(chmod(pin.fileSystemRepresentation, 0755) == 0);
        CHECK([nvmtl_ws_translator(main, "WindowServer") isEqual:pin]);
        CHECK(!nvmtl_ws_translator(main, "Firefox GPU Helper"));
        CHECK(!nvmtl_ws_translator(main, "WindowServerTest"));
        CHECK(!nvmtl_ws_translator(main, "iconservicesagent"));
        CHECK(!nvmtl_ws_translator(main, NULL));
        CHECK(chmod(pin.fileSystemRepresentation, 0775) == 0);
        CHECK(!nvmtl_ws_translator(main, "WindowServer"));
        CHECK([fm removeItemAtPath:pin error:NULL]);
        puts("PASS exact compositor translator, file mode, symlinks and process isolation");
    }
    return 0;
}

static int checkLoginRollback(NSString *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *cache = [dir stringByAppendingPathComponent:@"spvcache"];
    CHECK([fm createDirectoryAtPath:cache withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSString *old = [cache stringByAppendingPathComponent:@"same.fc1.previous.c3.spv"];
    NSString *current = [cache stringByAppendingPathComponent:@"same.fc1.current.c3.spv"];
    NSData *saved = [NSMutableData dataWithLength:1024 * 1024];
    NSData *fresh = [@"current" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([saved writeToFile:old atomically:YES] && [fresh writeToFile:current atomically:YES]);
    strlcpy(gXlateTag, "current", sizeof gXlateTag);
    nvmtl_spvcache_drop_stale(cache.fileSystemRepresentation, "WindowServer");
    strlcpy(gXlateTag, "previous", sizeof gXlateTag);
    nvmtl_spvcache_drop_stale(cache.fileSystemRepresentation, "WindowServer");
    CHECK([[NSData dataWithContentsOfFile:old] isEqual:saved]);
    CHECK([[NSData dataWithContentsOfFile:current] isEqual:fresh]);

    // The size limit can still evict the least recently used build.
    CHECK([fm setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:1]}
               ofItemAtPath:old error:NULL]);
    CHECK(setenv("NVMTL_SPVCACHE_MAX_MB", "1", 1) == 0);
    nvmtl_spvcache_trim_now(cache.fileSystemRepresentation);
    CHECK(![fm fileExistsAtPath:old] && [fm fileExistsAtPath:current]);

    // Ordinary app caches still discard mismatched builds.
    CHECK([saved writeToFile:old atomically:YES]);
    nvmtl_spvcache_drop_stale(cache.fileSystemRepresentation, "TestApp");
    CHECK([fm fileExistsAtPath:old] && ![fm fileExistsAtPath:current]);
    puts("PASS WindowServer rollback, size limit and app cache cleanup");
    return 0;
}

// Change only the device number in the saved record to replay a reboot.
// A device change while the file is being read must still fail.
static int checkIconVolume(NSString *dir, NSString *file, NSData *data) {
    struct stat st;
    uuid_t volume;
    CHECK(!nvmtl_icon_volume(file.fileSystemRepresentation, volume));
    const char *program = getprogname();
    setprogname("iconservicesagent");
    CHECK(stat(file.fileSystemRepresentation, &st) == 0);
    CHECK(nvmtl_icon_volume(file.fileSystemRepresentation, volume));
    CHECK(!nvmtl_icon_volume("/nonexistent/nvmtl-file", volume));
    NSData *expected = nvmtl_lib_sha256(data);
    for (int translator = 0; translator <= 1; ++translator) {
        unsigned long writes = gLkStored, hits = gLkHit;
        CHECK([nvmtl_file_key(file, data, &st, translator) isEqual:expected]);
        CHECK(gLkStored == ++writes);
        NSString *path = nil;
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
            if ([name hasPrefix:(translator ? @"xt2-" : @"lk2-")]) path = [dir stringByAppendingPathComponent:name];
        CHECK(path != nil);
        NSData *original = [NSData dataWithContentsOfFile:path];
        nvmtl_lk2_rec rec;
        CHECK(original.length == sizeof rec);
        memcpy(&rec, original.bytes, sizeof rec);
        CHECK(uuid_compare(rec.volume, volume) == 0);
        rec.file.dev ^= 1;
        CHECK([[NSData dataWithBytes:&rec length:sizeof rec] writeToFile:path atomically:YES]);
        CHECK([nvmtl_file_key(file, data, &st, translator) isEqual:expected]);
        CHECK(gLkHit == ++hits && gLkStored == writes);
        struct stat changed = st;
        changed.st_dev ^= 1;
        CHECK(!nvmtl_file_key(file, data, &changed, translator));
        for (int i = 0; i < 6; ++i) {
            memcpy(&rec, original.bytes, sizeof rec);
            size_t length = sizeof rec;
            switch (i) {
                case 0: rec.volume[0] ^= 1; break;
                case 1: rec.file.key[0] ^= 1; break;
                case 2: rec.file.ino ^= 1; break;
                case 3: rec.file.ctn ^= 1; break;
                case 4: rec.file.edge[0] ^= 1; break;
                case 5: --length; break;
            }
            CHECK([[NSData dataWithBytes:&rec length:length] writeToFile:path atomically:YES]);
            CHECK([nvmtl_file_key(file, data, &st, translator) isEqual:expected]);
            CHECK(gLkStored == ++writes && gLkHit == hits);
        }
    }
    setprogname(program);
    puts("PASS IconServices volume identity, renumbered device, file change, metadata and corrupt records");
    return 0;
}

#ifdef NVMTL_RX7700_TUNED
// Only change the saved device number, never the system file or the
// device number in the two live stat snapshots. All writes go to the
// test's private temporary directory.
static int checkWindowServerVolume(NSString *dir) {
    NSString *path = @"/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib";
    struct stat st;
    uuid_t volume;
    CHECK(stat(path.fileSystemRepresentation, &st) == 0);
    NSData *lib = nvmtl_map_system_metallib(path, &st);
    CHECK(lib && !nvmtl_ws_library_volume(path, &st, NO, volume));
    NSData *reference = nvmtl_lib_sha256(lib);
    const char *previous = getprogname();
    setprogname("WindowServer");
    CHECK(nvmtl_ws_library_volume(path, &st, NO, volume));
    CHECK(!nvmtl_ws_library_volume(path, &st, YES, volume));
    CHECK(!nvmtl_ws_library_volume(@"/Library/Frameworks/default.metallib", &st, NO, volume));
    CHECK(!nvmtl_ws_library_volume(@"/System/Library/Frameworks/../default.metallib", &st, NO, volume));
    CHECK(!nvmtl_ws_library_volume(dir, &st, NO, volume));
    struct stat changed = st;
    changed.st_uid = 501;
    CHECK(!nvmtl_ws_library_volume(path, &changed, NO, volume));
    changed = st;
    changed.st_mode |= 0020;
    CHECK(!nvmtl_ws_library_volume(path, &changed, NO, volume));
    changed = st;
    changed.st_dev ^= 1;
    CHECK(!nvmtl_libkey_for_file(path, lib, &changed));
    for (unsigned stable = 0; stable < 2; stable++) {
        if (stable) unsetenv("NVMTL_WS_VOLUME_OFF");
        else CHECK(setenv("NVMTL_WS_VOLUME_OFF", "1", 1) == 0);
        NSFileManager *fm = NSFileManager.defaultManager;
        NSSet *old = [NSSet setWithArray:[fm contentsOfDirectoryAtPath:dir error:NULL]];
        CHECK([nvmtl_libkey_for_file(path, lib, &st) isEqual:reference]);
        NSString *record = nil;
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL])
            if (![old containsObject:name] && [name hasPrefix:stable ? @"lk2-" : @"lk1-"])
                record = [dir stringByAppendingPathComponent:name];
        CHECK(record);
        NSData *original = [NSData dataWithContentsOfFile:record];
        CHECK(original.length == (stable ? sizeof(nvmtl_lk2_rec) : sizeof(nvmtl_lk1_rec)));
        nvmtl_lk2_rec rec = {0};
        memcpy(&rec, original.bytes, original.length);
        if (stable) CHECK(!uuid_compare(volume, rec.volume));
        double ms = 0;
        for (unsigned i = 0; i < 4; ++i) {
            rec.file.dev ^= 1;
            CHECK([[NSData dataWithBytes:&rec length:original.length] writeToFile:record atomically:YES]);
            unsigned long hits = gLkHit, stores = gLkStored;
            uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            NSData *got = nvmtl_libkey_for_file(path, lib, &st);
            ms += (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1e6;
            CHECK([got isEqual:reference] && gLkHit == hits + stable && gLkStored == stores + 1 - stable);
            rec.file.dev ^= 1;
        }
        printf("QuartzCore %lu bytes, renumbered record, %s mean %.3f ms\n",
               (unsigned long)lib.length, stable ? "volume" : "legacy", ms/4);
        if (stable) for (int i = 0; i < 7; ++i) {
            memcpy(&rec, original.bytes, sizeof rec);
            size_t len = sizeof rec;
            switch (i) {
                case 0: rec.volume[0] ^= 1; break;
                case 1: rec.file.key[0] ^= 1; break;
                case 2: rec.file.ino ^= 1; break;
                case 3: rec.file.mtn ^= 1; break;
                case 4: rec.file.ctn ^= 1; break;
                case 5: rec.file.edge[0] ^= 1; break;
                case 6: --len; break;
            }
            CHECK([[NSData dataWithBytes:&rec length:len] writeToFile:record atomically:YES]);
            unsigned long stores = gLkStored;
            CHECK([nvmtl_libkey_for_file(path, lib, &st) isEqual:reference] && gLkStored == stores + 1);
        }
    }
    setprogname(previous);
    puts("PASS WindowServer read-only APFS, isolated namespaces, device changes and corruption");
    return 0;
}
#endif

int main(void) {
    @autoreleasepool {
        CHECK(geteuid() >= 501 && getuid() == geteuid());
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
        @try {
            CHECK(setenv("NVMTL_AIRCACHE", dir.fileSystemRepresentation, 1) == 0);
            const char *flags[] = {"NVMTL_NO_LIBMEMO", "NVMTL_LIBMEMO_WEAK_TEST", "NVMTL_LIBMEMO_NOCTIME_TEST"};
            for (int i = 0; i < 3; i++) unsetenv(flags[i]);
            CHECK([nvmtl_aircache_dir() isEqualToString:dir]);
            CHECK(checkWritableCache(dir) == 0);
            NSString *file = [dir stringByAppendingPathComponent:@"translator"];
            CHECK([readTag(file) hasPrefix:@"private-"]);
            NSMutableData *data = [NSMutableData dataWithLength:256 * 1024];
            CHECK([data writeToFile:file atomically:YES]);
            NSString *expected = fullTag(data);
            CHECK([readTag(file) isEqual:expected] && gLkStored == 1);
            CHECK([readTag(file) isEqual:expected] && gLkHit == 1);
            for (int i = 0; i < 3; i++) {
                setenv(flags[i], "1", 1);
                CHECK([readTag(file) isEqual:expected] && gLkHit == 1 && gLkStored == 1);
                unsetenv(flags[i]);
            }

            NSString *record = nil;
            for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL])
                if ([name hasPrefix:@"xt1-"]) record = [dir stringByAppendingPathComponent:name];
            CHECK(record);
            NSMutableData *bytes = [NSMutableData dataWithContentsOfFile:record];
            CHECK(bytes.length == sizeof(nvmtl_lk1_rec));
            ((nvmtl_lk1_rec *)bytes.mutableBytes)->key[0] ^= 1;
            CHECK([bytes writeToFile:record atomically:YES]);
            CHECK([readTag(file) isEqual:expected] && gLkStored == 2);
            CHECK([[NSData data] writeToFile:record atomically:YES]);
            CHECK([readTag(file) isEqual:expected] && gLkStored == 3);

            // Same size and edges, different middle. Test both in-place and atomic updates.
            for (int replace = 0; replace <= 1; replace++) {
                ((uint8_t *)data.mutableBytes)[data.length / 2]++;
                CHECK([data writeToFile:file atomically:replace]);
                CHECK(![fullTag(data) isEqual:expected]);
                expected = fullTag(data);
                CHECK([readTag(file) isEqual:expected]);
                CHECK([readTag(file) isEqual:expected]);
            }
            CHECK(gLkStored == 5 && gLkHit == 3);
            // A regular metallib at the same path must retain its separate lk1
            // namespace. A stale stat snapshot must never populate either cache.
            struct stat before;
            CHECK(stat(file.fileSystemRepresentation, &before) == 0);
            NSData *regular = nvmtl_libkey_for_file(file, data, &before);
            CHECK([regular isEqual:nvmtl_lib_sha256(data)] && gLkStored == 6);
            CHECK([nvmtl_libkey_for_file(file, data, &before) isEqual:regular] && gLkHit == 4);
            CHECK([readTag(file) isEqual:expected] && gLkHit == 5);
            CHECK([data writeToFile:file atomically:YES]);
            CHECK(!nvmtl_libkey_for_file(file, data, &before));
            CHECK(!nvmtl_file_key(file, data, &before, YES));
            CHECK(gLkStored == 6 && gLkHit == 5);
            CHECK(checkIconVolume(dir, file, data) == 0);
            CHECK([fm removeItemAtPath:file error:NULL]);
            CHECK([readTag(file) hasPrefix:@"private-"]);
            puts("PASS translator tags, cache hits, disabled and weak modes, corruption, updates, metallib isolation, stale snapshots and removal");
            CHECK(checkLoginRollback(dir) == 0);
            CHECK(checkCompositorTranslator(dir) == 0);
#ifdef NVMTL_RX7700_TUNED
            CHECK(checkWindowServerVolume(dir) == 0);
#endif
            CHECK(checkMesaCache(dir) == 0);
        } @finally {
            [fm removeItemAtPath:dir error:NULL];
        }
    }
    return 0;
}
