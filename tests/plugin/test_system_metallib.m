// macOS on a read-only system volume, from the repository root:
// xcrun clang -O2 -fobjc-arc -I deps/mesa/include tests/plugin/test_system_metallib.m \
//   -framework Foundation -framework Metal -framework IOSurface -framework IOKit \
//   -framework CoreFoundation -o /tmp/test_system_metallib && /tmp/test_system_metallib
#import "../../src/metal-plugin/NVMTLDevice.m"

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test); return 1; } } while (0)

static int check_metadata(void) {
    // The two LLVM readers print the same function using different pointer syntax.
    NSArray *refs = @[@"!1", @"!2", @"!3"];
    for (NSString *head in @[@"ptr @sample", @"<4 x float> (<4 x float>, float)* @sample",
                             @"ptr @\"sample\""]) {
        NSString *entry = [head stringByAppendingString:@", !1, !2, !3"];
        CHECK([nvmtl_ci_function_refs(entry, @"sample") isEqual:refs]);
        CHECK(!nvmtl_ci_function_refs(entry, @"sam"));
        CHECK(!nvmtl_ci_function_refs(entry, @"sample2"));
        CHECK(!nvmtl_ci_function_refs(head, @"sample"));
        NVMTLFunction *fn = [NVMTLFunction new];
        fn->_fname = @"sample";
        fn->_stage = @"visible";
        fn->_air = [NSString stringWithFormat:
            @"\n!air.ci = !{!0}\n!0 = !{%@}\n!1 = !{!\"air.arg_type_name\", !\"float4\"}\n"
             "!2 = !{!4}\n!4 = !{!\"air.ci_builtin\", !\"air.arg_type_name\", !\"float2\", !\"air.arg_name\", !\"pos\"}\n", entry];
        CHECK(fn.functionType == (MTLFunctionType)4);
        CHECK([fn.arguments count] == 1);
        CHECK([[fn.arguments.firstObject name] isEqual:@"pos"]);
        CHECK([(NVMTLType *)fn.returnType dataType] == MTLDataTypeFloat4);
    }
    CHECK(!nvmtl_ci_function_refs(nil, @"sample"));
    CHECK(!nvmtl_ci_function_refs(@"ptr @\"sample, !1", @"sample"));
    for (NSString *stage in @[@"vertex", @"fragment", @"kernel", @"mesh", @"object"]) {
        NSString *ll = [NSString stringWithFormat:
            @"define void @sample() {}\n!air.%@ = !{!2}\n!2 = !{ptr @\"sample\", !3}", stage];
        NSString *name = nil, *found = nil;
        CHECK(nvmtl_entry_of(ll, &name, &found));
        CHECK([name isEqual:@"sample"] && [found isEqual:stage]);
    }
    for (NSString *newline in @[@"\n", @"\r\n"]) {
        NSString *ll = [@[@"declare void @local()", @"  call void @other()",
                          @"define void @local() {}", @"declare void @air.abs()",
                          @"declare void @\"another.fn\"()"] componentsJoinedByString:newline];
        NSArray *ext = nvmtl_externs_uncached(@{@"sample":ll, @"alias":ll});
        CHECK([ext isEqual:@[@"another.fn"]]);
    }
    return 0;
}

static int check_index(void) {
    const uint32_t words[] = {0x0b17c0de, 0, 20, 4, 0, 42};
    NSData *data = [NSData dataWithBytes:words length:sizeof words];
    NSDictionary *stages = nil, *airs = nil;
    NSArray *ext = nil;
    NSMutableDictionary *record = [@{@"v":@1, @"length":@(data.length), @"externs":@[],
                                     @"blobs":@[@[@0, @[@"a", @"b"], @"visible"]]} mutableCopy];
    CHECK(nvmtl_index_from_record(data, record, &stages, &airs, &ext));
    CHECK(airs.count == 2 && [stages[@"b"] isEqual:@"visible"]);
    record[@"v"] = @2;
    CHECK(!nvmtl_index_from_record(data, record, &stages, &airs, &ext));
    record[@"v"] = @1;
    record[@"externs"] = @[@42];
    CHECK(!nvmtl_index_from_record(data, record, &stages, &airs, &ext));
    record[@"externs"] = @[];
    for (NSArray *row in @[@[@(-1), @"a", @"kernel"], @[@1, @"a", @"kernel"],
                           @[@0.25, @"a", @"kernel"], @[@0, @[@"a", @2], @"visible"],
                           @[@0, @[], @"visible"], @[@0, @"a", @"unknown"],
                           @[@0, @"", @"kernel"], @[@0, @[@"a"], @"kernel"]]) {
        record[@"blobs"] = @[row];
        CHECK(!nvmtl_index_from_record(data, record, &stages, &airs, &ext));
    }
    CHECK(nvmtl_air_span(data.bytes, data.length, 0) == data.length);
    CHECK(!nvmtl_air_span(data.bytes, data.length - 1, 0));
    CHECK(!nvmtl_air_span(data.bytes, 19, 0));
    CHECK(!nvmtl_air_span(data.bytes, data.length, NSUIntegerMax));

    // Use a private cache and distinct, equal digests to exercise concurrent
    // cold lookups without requiring LLVM or submitting any GPU commands.
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSFileManager *fm = NSFileManager.defaultManager;
    CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
    @try {
        CHECK(setenv("NVMTL_AIRCACHE", dir.fileSystemRepresentation, 1) == 0);
        CHECK([nvmtl_aircache_dir() isEqual:dir]);
        record[@"blobs"] = @[@[@0, @"sample", @"kernel"]];
        record[@"externs"] = @[@"imported"];
        CHECK([record writeToFile:nvmtl_idx_path(nvmtl_lib_sha256(data)) atomically:YES]);
        NSMutableArray *hits = [NSMutableArray array];
        dispatch_apply(12, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
            @autoreleasepool {
                NSDictionary *s = nil, *a = nil;
                NSDictionary *f = nvmtl_translate_metallib(data, &s, &a);
                if ([s[@"sample"] isEqual:@"kernel"] && [f[@"sample"] isEqual:data] &&
                    [nvmtl_externs_of_airs(a) isEqual:@[@"imported"]]) {
                    @synchronized (hits) { [hits addObject:f]; }
                }
            }
        });
        CHECK(hits.count == 12);
        for (NSDictionary *hit in hits) CHECK(hit == hits.firstObject);
    } @finally {
        [fm removeItemAtPath:dir error:NULL];
    }
    return 0;
}

int main(void) {
    @autoreleasepool {
        CHECK(check_metadata() == 0);
        CHECK(check_index() == 0);
        NSString *path = @"/System/Library/Frameworks/QuartzCore.framework/Resources/default.metallib";
        struct stat st;
        CHECK(stat(path.fileSystemRepresentation, &st) == 0);
        CHECK(!nvmtl_map_system_metallib(path, NULL));
        CHECK(!nvmtl_map_system_metallib(nil, &st));
        struct stat changed = st;
        changed.st_ino++;
        CHECK(!nvmtl_map_system_metallib(path, &changed));
        CHECK(setenv("NVMTL_NO_LIBMAP", "1", 1) == 0);
        CHECK(!nvmtl_map_system_metallib(path, &st));
        CHECK(unsetenv("NVMTL_NO_LIBMAP") == 0);

        // A cached function may outlive both the caller and the library object.
        NSData *slice;
        @autoreleasepool {
            NSData *mapped = nvmtl_map_system_metallib(path, &st);
            CHECK(mapped.length == (NSUInteger)st.st_size);
            CHECK([mapped isEqualToData:[NSData dataWithContentsOfFile:path]]);
            const uint8_t *bytes = mapped.bytes;
            const uint8_t *blob = memmem(bytes, mapped.length, "\xde\xc0\x17\x0b", 4);
            CHECK(blob && blob + 20 <= bytes + mapped.length);
            NSDictionary *entry = @{@"v": @1, @"length": @(mapped.length), @"externs": @[],
                                    @"blobs": @[@[@(blob - bytes), @"sample", @"fragment"]]};
            NSDictionary *stages = nil, *airs = nil;
            NSArray *ext = nil;
            slice = nvmtl_index_from_record(mapped, entry, &stages, &airs, &ext)[@"sample"];
            CHECK(slice.length >= 20 && slice.bytes == blob);
        }
        CHECK(memcmp(slice.bytes, "\xde\xc0\x17\x0b", 4) == 0);

        // Even an absolute /System path can lead to the writable Data volume.
        NSString *file = [NSTemporaryDirectory().stringByResolvingSymlinksInPath
            stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        CHECK([[NSMutableData dataWithLength:1024 * 1024] writeToFile:file atomically:YES]);
        @try {
            CHECK(stat(file.fileSystemRepresentation, &st) == 0);
            CHECK(!nvmtl_map_system_metallib(file, &st));
            NSString *alias = [@"/System/Volumes/Data" stringByAppendingString:file];
            CHECK(!nvmtl_map_system_metallib(alias, &st));
        } @finally {
            [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
        }
        puts("PASS Core Image metadata, library indexing, mapping, lazy slice lifetime and fallback");
    }
}
