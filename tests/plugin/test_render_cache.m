// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// xcrun clang -O2 -fobjc-arc -I deps/mesa/include tests/plugin/test_render_cache.m \
//   -framework Foundation -framework Metal -framework IOSurface -framework IOKit \
//   -framework CoreFoundation -o /tmp/test_render_cache && /tmp/test_render_cache
#import "../../src/metal-plugin/NVMTLDevice.m"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)

// Optional integration check. Place the translator next to the test executable
// and pass a SPIR-V render module followed by optional compute modules
// from an isolated test.
static nvmtl_lower_ex_fn original_lower;
static unsigned calls;
static int count_lower(const uint8_t *src, size_t len, uint32_t flags,
                       uint8_t **out, size_t *size, uint32_t *info, char *err, size_t cap) {
    ++calls;
    return original_lower(src, len, flags, out, size, info, err, cap);
}

static int compare_render(NSString *file) {
    NSData *input = [NSData dataWithContentsOfFile:file];
    CHECK(nvmtl_is_spirv(input) && nvmtl_use_guarded_render_cache("NotificationCenter", input.length));
    CHECK(nvmtl_xlate_ready() && xlate_lower && xlate_lower_ex && xlate_free);
    g_scalar_layout = 1;
    // Reference the original two-pass decision even if this test executable
    // is itself inside an app bundle.
    uint32_t info[4];
    NSData *expected = nvmtl_address_shader_g_uncached(input.bytes, input.length, 0, info);
    if (expected && (info[0] || info[2]))
        expected = nvmtl_address_shader_g_uncached(input.bytes, input.length, 1, NULL);
    CHECK(expected && nvmtl_is_spirv(expected));
    original_lower = xlate_lower_ex;
    xlate_lower_ex = count_lower;
    // Bypass the process memo so the second lookup has to use the disk cache.
    for (unsigned i = 0; i < 2; ++i) {
        uint32_t report[4];
        NSData *result = nvmtl_address_shader_g_uncached(input.bytes, input.length,
                                                        i ? NVMTL_SAFE_RENDER : NVMTL_APP_RENDER, report);
        CHECK(calls == 1 && [result isEqual:expected]);
    }
    // A cache hit serves only render. A compute request must still get
    // exactly the alignment mask reported by the original translator.
    uint32_t actual[4];
    CHECK(nvmtl_address_shader_g(input.bytes, input.length, 0, actual));
    CHECK(calls == 2 && !memcmp(actual, info, sizeof info));
    CHECK([nvmtl_address_shader(input.bytes, input.length) isEqual:expected]);
    if (nvmtl_use_app_render_cache(input.length)) CHECK(calls == 2);
    CHECK(!setenv("NVMTL_SPVCACHE_OFF", "1", 1));
    CHECK(!nvmtl_address_shader_g_uncached(input.bytes, input.length, NVMTL_APP_RENDER, actual));
    unsetenv("NVMTL_SPVCACHE_OFF");
    xlate_lower_ex = original_lower;
    puts("PASS original, guarded and disk-cached render shaders match");
    return 0;
}

static uint32_t nextSlot, expectedBinding;
static BOOL badSlot;
static VKAPI_ATTR void VKAPI_CALL check_fill(VkDevice dev, uint32_t count, const VkWriteDescriptorSet *w,
                                            uint32_t copies, const VkCopyDescriptorSet *src) {
    if (count != 1 || !w || !w->descriptorCount || !w->pImageInfo || copies || src ||
        w->sType != VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET || w->dstBinding != expectedBinding ||
        w->dstArrayElement != nextSlot || w->dstSet != (VkDescriptorSet)1 ||
        w->descriptorType != (expectedBinding ? VK_DESCRIPTOR_TYPE_SAMPLER : VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE)) {
        badSlot = YES;
        return;
    }
    for (uint32_t i = 0; i < w->descriptorCount; i++) {
        const VkDescriptorImageInfo *slot = &w->pImageInfo[i];
        if (expectedBinding) {
            if (slot->sampler != (VkSampler)2 || slot->imageView || slot->imageLayout != VK_IMAGE_LAYOUT_UNDEFINED)
                badSlot = YES;
        } else if (slot->sampler || slot->imageView != (VkImageView)3 ||
                   slot->imageLayout != VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL) badSlot = YES;
    }
    nextSlot += w->descriptorCount;
}

static int check_heap(void) {
    PFN_vkUpdateDescriptorSets old = pvkUpdateDescriptorSets;
    pvkUpdateDescriptorSets = check_fill;
    VkDescriptorImageInfo image = { VK_NULL_HANDLE, (VkImageView)3, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    nvmtl_fill_heap_locked((VkDescriptorSet)1, 0, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, NVMTL_BINDLESS_SLOTS, image);
    CHECK(!badSlot && nextSlot == NVMTL_BINDLESS_SLOTS);
    nextSlot = 0;
    expectedBinding = 1;
    nvmtl_fill_heap_locked((VkDescriptorSet)1, 1, VK_DESCRIPTOR_TYPE_SAMPLER, NVMTL_BINDLESS_SAMPLER_SLOTS,
                            (VkDescriptorImageInfo){ (VkSampler)2, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED });
    CHECK(!badSlot && nextSlot == NVMTL_BINDLESS_SAMPLER_SLOTS);
    expectedBinding = nextSlot = 0;
    nvmtl_fill_heap_locked((VkDescriptorSet)1, 0, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, 2051, image);
    CHECK(!badSlot && nextSlot == 2051);
    pvkUpdateDescriptorSets = old;
    puts("PASS complete dummy texture and sampler bindings including a partial final batch");
    return 0;
}

static int compare_icon_compute(NSString *file) {
    NSData *input = [NSData dataWithContentsOfFile:file];
    CHECK(nvmtl_is_spirv(input) && nvmtl_use_guarded_icon_compute("iconservicesagent", input.length));
    // Compare with a fresh, explicitly conservative translation. Neither
    // request may reuse an address report from the process memo.
    uint32_t report[4];
    NSData *expected = nvmtl_address_shader_g_uncached(input.bytes, input.length, 1, report);
    CHECK(expected && nvmtl_is_spirv(expected));
    calls = 0;
    original_lower = xlate_lower_ex;
    xlate_lower_ex = count_lower;
    for (unsigned i = 0; i < 2; ++i) {
        NSData *actual = nvmtl_address_shader_g_uncached(input.bytes, input.length,
                                                        NVMTL_SAFE_ICON_COMPUTE, report);
        CHECK(calls == 1 && [actual isEqual:expected]);
    }
    // The regular compute path must still ask for its binding report.
    CHECK(nvmtl_address_shader_g_uncached(input.bytes, input.length, 0, report));
    CHECK(calls == 2);
    xlate_lower_ex = original_lower;
    puts("PASS IconServices compute cache matches safe translation and isolates binding reports");
    return 0;
}

static int exercise(NSString *dir) {
    CHECK(!check_heap());
    CHECK(nvmtl_desktop_executable("/Applications/Safari.app/Contents/MacOS/Safari"));
    CHECK(nvmtl_desktop_executable("/System/Applications/System Settings.app/Contents/MacOS/System Settings"));
    CHECK(nvmtl_desktop_executable("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"));
    CHECK(!nvmtl_desktop_executable("/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"));
    CHECK(!nvmtl_desktop_executable("/System/Library/CoreServices/WindowServer"));
    CHECK(!nvmtl_desktop_executable("/Applications/Test.app/Contents/MacOS/support/service"));
    CHECK(!nvmtl_desktop_executable("/Applications/Test.app/Contents/MacOS/"));
    CHECK(!nvmtl_desktop_executable(NULL));
    CHECK(!nvmtl_use_app_render_cache(NVMTL_APP_MIN_SHADER - 4));
    CHECK(!nvmtl_use_app_render_cache(NVMTL_APP_MIN_SHADER + 1));
    CHECK(!nvmtl_use_app_render_cache(NVMTL_WS_MAX_SHADER + 4));
    NSString *air = [dir stringByAppendingPathComponent:@"aircache"];
    CHECK(!setenv("NVMTL_AIRCACHE", air.fileSystemRepresentation, 1));
    CHECK(!setenv("NVMTL_SPVCACHE_KEEP_STALE", "1", 1));
    CHECK(!setenv("NVMTL_SPVCACHE_MAX_MB", "0", 1));
    CHECK(!nvmtl_use_guarded_render_cache(NULL, 200000));
    CHECK(!nvmtl_use_guarded_render_cache("SecurityAgent", 200000));
    CHECK(!nvmtl_use_guarded_render_cache("WindowServer", 4096));
    CHECK(!nvmtl_use_guarded_render_cache("WindowServer", NVMTL_WS_MAX_SHADER + 1));
    CHECK(nvmtl_use_guarded_render_cache("WindowServer", 200000));
    CHECK(!setenv("NVMTL_WS_LOWER_OFF", "1", 1));
    CHECK(!nvmtl_use_guarded_render_cache("WindowServer", 200000));
    unsetenv("NVMTL_WS_LOWER_OFF");

    CHECK(!nvmtl_use_guarded_render_cache("NotificationCenterUI", 2220));
    CHECK(!nvmtl_use_guarded_render_cache("NotificationCenter", 16));
    CHECK(!nvmtl_use_guarded_render_cache("NotificationCenter", 2221));
    CHECK(!nvmtl_use_guarded_render_cache("NotificationCenter", NVMTL_WS_MAX_SHADER + 4));
    CHECK(nvmtl_use_guarded_render_cache("NotificationCenter", 2220));
    CHECK(!setenv("NVMTL_NC_LOWER_OFF", "1", 1));
    CHECK(!nvmtl_use_guarded_render_cache("NotificationCenter", 2220));
    CHECK(nvmtl_use_guarded_render_cache("WindowServer", 200000));
    unsetenv("NVMTL_NC_LOWER_OFF");

    CHECK(!nvmtl_use_guarded_render_cache("Dock", 2220));
    CHECK(!nvmtl_use_guarded_render_cache("iconservicesd", 2220));
    CHECK(!nvmtl_use_guarded_render_cache("iconservicesagent", 16));
    CHECK(!nvmtl_use_guarded_render_cache("iconservicesagent", 2221));
    CHECK(!nvmtl_use_guarded_render_cache("iconservicesagent", NVMTL_WS_MAX_SHADER + 4));
    CHECK(nvmtl_use_guarded_render_cache("iconservicesagent", 2220));
    CHECK(nvmtl_use_guarded_icon_compute("iconservicesagent", 2220));
    CHECK(!nvmtl_use_guarded_icon_compute("iconservicesagent", 2221));
    CHECK(!nvmtl_use_guarded_icon_compute("iconservicesagent", NVMTL_WS_MAX_SHADER + 4));
    CHECK(!nvmtl_use_guarded_icon_compute(NULL, 2220));
    CHECK(!nvmtl_use_guarded_icon_compute("iconservicesd", 2220));
    CHECK(!nvmtl_use_guarded_icon_compute("Dock", 2220));
    CHECK(!nvmtl_use_guarded_icon_compute("NotificationCenter", 2220));
    CHECK(!nvmtl_use_guarded_icon_compute("WindowServer", 200000));
    CHECK(!setenv("NVMTL_ICON_LOWER_OFF", "1", 1));
    CHECK(!nvmtl_use_guarded_icon_compute("iconservicesagent", 2220));
    CHECK(!nvmtl_use_guarded_render_cache("iconservicesagent", 2220));
    CHECK(nvmtl_use_guarded_render_cache("NotificationCenter", 2220));
    CHECK(nvmtl_use_guarded_render_cache("WindowServer", 200000));
    unsetenv("NVMTL_ICON_LOWER_OFF");

    // Exercise the record format without submitting a shader to a device.
    uint32_t words[] = {0x07230203, 0x10000, 0, 1, 0};
    NSData *input = [NSData dataWithBytes:words length:sizeof words];
    uint8_t key[32], other[32];
    strlcpy(gXlateTag, "private-test", sizeof gXlateTag);
    CHECK(!nvmtl_ws_lower_path(input, 1, key));
    snprintf(gXlateTag, sizeof gXlateTag, "sha256-%064d", 1);
    NSString *file = nvmtl_ws_lower_path(input, 1, key);
    CHECK(file && [file.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent isEqual:dir]);
    CHECK(!nvmtl_ws_lower_read(file, key));
    nvmtl_ws_lower_store(file, key, words, sizeof words);
    CHECK([nvmtl_ws_lower_read(file, key) isEqual:input]);
    CHECK(![file isEqual:nvmtl_ws_lower_path(input, 3, other)]);
    CHECK(!nvmtl_ws_lower_read(file, other));
    snprintf(gXlateTag, sizeof gXlateTag, "sha256-%064d", 2);
    CHECK(![file isEqual:nvmtl_ws_lower_path(input, 1, other)]);
    CHECK(!nvmtl_ws_lower_read(file, other));
    CHECK(!setenv("NVMTL_SPVCACHE_OFF", "1", 1));
    CHECK(!nvmtl_use_guarded_icon_compute("iconservicesagent", 2220));
    CHECK(!nvmtl_ws_lower_path(input, 1, other));
    unsetenv("NVMTL_SPVCACHE_OFF");

    NSString *link = [file stringByAppendingString:@".link"];
    CHECK(!symlink(file.fileSystemRepresentation, link.fileSystemRepresentation));
    CHECK(!nvmtl_ws_lower_read(link, key));
    CHECK(!chmod(file.fileSystemRepresentation, 0666));
    CHECK(!nvmtl_ws_lower_read(file, key));
    CHECK(!chmod(file.fileSystemRepresentation, 0600));
    NSMutableData *record = [NSMutableData dataWithContentsOfFile:file];
    CHECK(record.length == 32 + sizeof words);
    ((uint8_t *)record.mutableBytes)[record.length - 1] ^= 1;
    CHECK([record writeToFile:file atomically:YES] && !nvmtl_ws_lower_read(file, key));
    CHECK([[NSData data] writeToFile:file atomically:YES] && !nvmtl_ws_lower_read(file, key));
    nvmtl_ws_lower_store(file, key, words, sizeof words);
    CHECK([nvmtl_ws_lower_read(file, key) isEqual:input]);
    puts("PASS compositor shader cache scope, identity, corruption and fallback");
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
        @try {
            CHECK(exercise(dir) == 0);
            if (argc >= 2) CHECK(compare_render(@(argv[1])) == 0);
            for (int i = 2; i < argc; ++i)
                CHECK(compare_icon_compute(@(argv[i])) == 0);
            return 0;
        }
        @finally { [fm removeItemAtPath:dir error:NULL]; }
    }
}
