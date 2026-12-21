// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// xcrun clang -O2 -fobjc-arc -I deps/mesa/include tests/plugin/test_icon_link_cache.m \
//   -framework Foundation -framework Metal -framework IOSurface -framework IOKit \
//   -framework CoreFoundation -o /tmp/test_icon_link_cache && /tmp/test_icon_link_cache
#define NVMTL_XLATE_LIB "/dev/null"
#import "../../src/metal-plugin/NVMTLDevice.m"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)

// Exercise the function and pipeline paths with a synthetic translator.
// One constant compiles out the call. Another requires the current effect.
static unsigned probes, links;
static BOOL refsAvailable = YES;
static int unused_translate(const char *a, const char *s, uint8_t **o, size_t *z, char *e, size_t n) { return -1; }
static void release_output(uint8_t *bytes, size_t size) { free(bytes); }
static int reflect(const char *air, const char *stage, uint8_t **out, size_t *len, char *e, size_t cap) {
    const char *json = !strcmp(air, "library") ? "{\"bindings\":[]}" :
        "{\"bindings\":[{\"kind\":\"EmbeddedArgBufferTexture\"}]}";
    *out = (uint8_t *)strdup(json);
    *len = strlen(json);
    return 0;
}
static int check_binding_reuse(void) {
    NVMTLFunction *fn = [NVMTLFunction new];
    fn->_air = @"direct";
    fn->_stage = @"fragment";
    char error[512] = {0};
    xlate_refl = reflect;
    CHECK(nvmtl_embedded_bindings(fn).count == 1 && fn->_refl.count);
    NSDictionary *first = fn->_refl;
    CHECK(nvmtl_function_reflection(fn) == first);
    CHECK(nvmtl_binding_reflection(fn, fn->_air, error, sizeof error) == first);
    // An AIR fallback from the library must neither use nor overwrite
    // the function's own binding information.
    NSDictionary *other = nvmtl_binding_reflection(fn, @"library", error, sizeof error);
    CHECK(other && [other[@"bindings"] count] == 0 && fn->_refl == first);
    setenv("NVMTL_REFLCACHE_OFF", "1", 1);
    CHECK(nvmtl_binding_reflection(fn, fn->_air, error, sizeof error) != first);
    unsetenv("NVMTL_REFLCACHE_OFF");
    setprogname("WindowServer");
    fn->_refl = nil;
    CHECK(nvmtl_binding_reflection(fn, fn->_air, error, sizeof error) && !fn->_refl);
    setprogname("iconservicesagent");
    xlate_refl = NULL;
    puts("PASS IconServices binding reuse, library fallback and process scope");
    return 0;
}
static int visible_refs(const char *air, uint8_t **out, size_t *len, char *e, size_t cap) {
    if (!refsAvailable) return -1;
    *out = (uint8_t *)strdup("[\"effect\"]");
    *len = strlen((const char *)*out);
    return 0;
}
static int link_effect(const char *a, const char *s, const char *const *names, const char *const *modules,
                       size_t count, uint8_t **out, size_t *len, char *e, size_t cap) {
    ++links;
    if (count != 1 || strcmp(names[0], "effect")) return -1;
    *out = (uint8_t *)strdup(modules[0]);
    *len = strlen(modules[0]);
    return 0;
}
static int specialize(const char *air, const char *stage, const uint32_t *idx, const uint32_t *sizes,
                      const uint8_t *const *values, size_t count, uint8_t **out, size_t *len, char *e, size_t cap) {
    if (count != 1 || sizes[0] != 1) return -1;
    if (strncmp(air, "define", 6)) {
        ++probes;
        if (*values[0]) {
            snprintf(e, cap, "%s", *values[0] == 2 ? "resource exhausted" :
                     "unknown global value @effect.MTL_UNRESOLVED_VISIBLE_FN");
            return -1;
        }
    }
    uint32_t words[] = {0x07230203, 0x10000, 0, strstr(air, "second") ? 3u : 2u, 0};
    *len = sizeof words;
    *out = malloc(*len);
    memcpy(*out, words, *len);
    return 0;
}

static NVMTLFunction *function(NSString *air, NSString *name, uint8_t value) {
    NVMTLLibrary *lib = [NVMTLLibrary new];
    lib->_airs = @{name:air};
    lib->_stages = @{name:@"fragment"};
    lib->_fns = @{name:[NSData data]};
    MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
    [cv setConstantValue:&value type:MTLDataTypeUChar atIndex:0];
    return (NVMTLFunction *)[lib newFunctionWithName:name constantValues:cv error:NULL];
}
static NVMTLFunction *linkWith(NVMTLFunction *fn, NSString *body) {
    NVMTLFunction *effect = [NVMTLFunction new];
    effect->_fname = @"effect";
    effect->_air = [@"define void @effect() " stringByAppendingString:body];
    MTLLinkedFunctions *lf = [MTLLinkedFunctions new];
    lf.functions = @[effect];
    return (NVMTLFunction *)nvmtl_link_stage(fn, lf, nil, NULL);
}

static int exercise(NSString *dir) {
    setprogname("iconservicesagent");
    // Only immutable loader output can share the flags between variants.
    CHECK(nvmtl_air_text_flags(nil) == 0);
    CHECK(nvmtl_air_text_flags(@"") == NVMTL_AIRF_KNOWN);
    NSString *padding = [@"" stringByPaddingToLength:4096 withString:@"x" startingAtIndex:0];
    NSString *plain = nvmtl_air_text_made([padding stringByAppendingString:@"@air.dyld_lib_tabl"]);
    CHECK(nvmtl_air_text_flags(plain) == NVMTL_AIRF_KNOWN);
    NSString *linked = nvmtl_air_text_made([padding stringByAppendingString:@"@air.dyld_lib_table"]);
    uint32_t linkedFlags = NVMTL_AIRF_KNOWN | NVMTL_AIRF_DYLD_TABLE;
    CHECK(nvmtl_air_text_flags(linked) == linkedFlags);
    NSNumber *cached = objc_getAssociatedObject(linked, NVMTL_AIRFLAGS_KEY);
    CHECK(cached != nil && cached.unsignedIntValue == linkedFlags);
    CHECK(nvmtl_air_text_flags(linked) == linkedFlags);
    NSString *isect = @"!\"air.intersection_function_table\"";
    NSString *unicode = [@"\u2603" stringByAppendingString:isect];
    CHECK(nvmtl_air_text_flags(unicode) == (NVMTL_AIRF_KNOWN | NVMTL_AIRF_ISECT_TABLE));
    NSMutableString *changing = [linked mutableCopy];
    CHECK(nvmtl_air_text_flags(changing) == linkedFlags);
    unichar zero = 0;
    [changing appendString:[NSString stringWithCharacters:&zero length:1]];
    [changing appendString:isect];
    CHECK(nvmtl_air_text_flags(changing) == (linkedFlags | NVMTL_AIRF_ISECT_TABLE));
    CHECK(objc_getAssociatedObject(changing, NVMTL_AIRFLAGS_KEY) == nil);
    setenv("NVMTL_AIRCACHE", [dir stringByAppendingPathComponent:@"aircache"].fileSystemRepresentation, 1);
    setenv("NVMTL_SPVCACHE_KEEP_STALE", "1", 1);
    setenv("NVMTL_SPVCACHE_MAX_MB", "0", 1);
    (void)nvmtl_xlate_ready();
    xlate = unused_translate;
    xlate_vrefs = visible_refs;
    xlate_free = release_output;
    xlate_fc = specialize;
    xlate_link = link_effect;
    strlcpy(gXlateTag, "sha256-test", sizeof gXlateTag);

    CHECK(check_binding_reuse() == 0);
    nvk_image image = {.mtl_type = MTLTextureType2D, .layers = 1, .mips = 1, .samples = 1};
    CHECK(nvmtl_icon_feedback_target(getprogname(), &image, MTLPixelFormatRGBA16Float));
    CHECK(!nvmtl_icon_feedback_target("WindowServer", &image, MTLPixelFormatRGBA16Float));
    CHECK(!nvmtl_icon_feedback_target(getprogname(), &image, MTLPixelFormatBGRA8Unorm));
    setenv("NVMTL_ICON_SNAPSHOT_OFF", "1", 1);
    CHECK(!nvmtl_icon_feedback_target(getprogname(), &image, MTLPixelFormatRGBA16Float));
    unsetenv("NVMTL_ICON_SNAPSHOT_OFF");
    image.samples = 4;
    CHECK(!nvmtl_icon_feedback_target(getprogname(), &image, MTLPixelFormatRGBA16Float));

    NVMTLFunction *first = function(@"wrapper", @"draw", 1);
    CHECK(first && first->_needsLink && probes == 1);
    NSString *path = objc_getAssociatedObject(first, &nvmtl_pending_icon_link);
    CHECK(path && [path hasPrefix:dir] && !nvmtl_icon_link_read(path));
    CHECK(!nvmtl_link_stage(first, nil, nil, NULL) && !nvmtl_icon_link_read(path));
    NVMTLFunction *a = linkWith(first, @"first");
    CHECK(a && nvmtl_is_spirv(a->_spirv) && nvmtl_icon_link_read(path));
    [nvmtl_memo() removeAllObjects];
    NVMTLFunction *again = function(@"wrapper", @"draw", 1);
    CHECK(again && again->_needsLink && probes == 1);
    NVMTLFunction *b = linkWith(again, @"second");
    CHECK(b && ![a->_spirv isEqual:b->_spirv] && links == 3);

    NVMTLFunction *standalone = function(@"wrapper", @"draw", 0);
    CHECK(standalone && !standalone->_needsLink && standalone->_spirv && probes == 2);
    NVMTLFunction *transient = function(@"wrapper", @"draw", 2);
    CHECK(transient && !objc_getAssociatedObject(transient, &nvmtl_pending_icon_link));
    CHECK(linkWith(transient, @"first") && probes == 3);
    CHECK(function(@"wrapper", @"draw", 2) && probes == 4);
    CHECK(function(@"new wrapper", @"draw", 1) && probes == 5);
    CHECK(function(@"wrapper", @"different", 1) && probes == 6);
    strlcpy(gXlateTag, "sha256-other", sizeof gXlateTag);
    CHECK(function(@"wrapper", @"draw", 1) && probes == 7);
    strlcpy(gXlateTag, "sha256-test", sizeof gXlateTag);
    refsAvailable = NO;
    CHECK(function(@"wrapper", @"draw", 1) && probes == 8);
    refsAvailable = YES;
    setprogname("Dock");
    CHECK(function(@"wrapper", @"draw", 1) && probes == 9);
    setprogname("iconservicesagent");
    for (NSString *flag in @[@"NVMTL_ICON_LINK_OFF", @"NVMTL_LINKCACHE_OFF", @"NVMTL_SPVCACHE_OFF", @"NVMTL_FCCACHE_OFF"]) {
        unsigned before = probes;
        setenv(flag.UTF8String, "1", 1);
        CHECK(function(@"wrapper", @"draw", 1) && probes == before + 1);
        unsetenv(flag.UTF8String);
    }
    CHECK(!nvmtl_icon_link_path("iconservicesagent", @"vertex", nil, nil));
    CHECK(nvmtl_icon_link_required(@"a live path but no linked function supplies it"));
    CHECK(!nvmtl_icon_link_required(@"invalid module"));
    CHECK(!chmod(path.fileSystemRepresentation, 0666) && !nvmtl_icon_link_read(path));
    CHECK(!chmod(path.fileSystemRepresentation, 0600));
    CHECK([nvmtl_icon_link_record(@"wrong") writeToFile:path atomically:YES] && !nvmtl_icon_link_read(path));
    CHECK([[NSData data] writeToFile:path atomically:YES] && !nvmtl_icon_link_read(path));
    unsigned before = probes;
    CHECK(linkWith(function(@"wrapper", @"draw", 1), @"first") && probes == before + 1);
    CHECK(nvmtl_icon_link_read(path));
    NSString *other = [path stringByAppendingString:@".other"];
    CHECK(!rename(path.fileSystemRepresentation, other.fileSystemRepresentation));
    CHECK(!symlink(other.fileSystemRepresentation, path.fileSystemRepresentation) && !nvmtl_icon_link_read(path));
    puts("PASS icon link reuse, live effects, variant isolation, failed links, bypass and cache repair");
    return 0;
}

int main(void) {
    @autoreleasepool {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
        @try { return exercise(dir); }
        @finally { [fm removeItemAtPath:dir error:NULL]; }
    }
}
