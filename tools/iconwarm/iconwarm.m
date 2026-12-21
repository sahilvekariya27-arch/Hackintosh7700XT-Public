// One user-session pass. Ask IconServices for real pixels, without opening apps.
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static double deadline;
static unsigned draws, empty;
static BOOL available(void) { return draws < 1600 && now() < deadline; }

// On some logins the system replaces this index after the Dock has started.
// Observe its identity only. If absent, continue without waiting for it.
static ino_t cacheIndex(void) {
    static NSString *indexPath;
    if (!indexPath) {
        char dir[PATH_MAX];
        size_t length = confstr(_CS_DARWIN_USER_CACHE_DIR, dir, sizeof(dir));
        if (!length || length > sizeof(dir)) return 0;
        indexPath = [@(dir) stringByAppendingPathComponent:@"com.apple.iconservices/store.index"];
    }
    struct stat st;
    return lstat(indexPath.fileSystemRepresentation, &st) == 0 ? st.st_ino : 0;
}

// Only walk local app directories. Do not descend into bundles, symlinks or mounts.
static NSArray<NSString *> *applications(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSet];
    NSString *core = @"/System/Library/CoreServices";
    for (NSString *name in @[@"Finder", @"Dock", @"ControlCenter", @"NotificationCenter",
                              @"Spotlight", @"SystemUIServer", @"Siri"]) {
        NSString *path = [core stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"app"]];
        if ([fm fileExistsAtPath:path]) [apps addObject:path];
    }
    // Safari is an Apple-managed symlink on recent systems.
    NSString *safari = @"/Applications/Safari.app";
    NSString *target = safari.stringByResolvingSymlinksInPath;
    if (([target hasPrefix:@"/System/Cryptexes/App/"] ||
         [target hasPrefix:@"/System/Volumes/Preboot/Cryptexes/App/"]) && [fm fileExistsAtPath:safari])
        [apps addObject:safari];

    for (NSString *path in @[@"/System/Applications", @"/Applications",
                              [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"],
                              [core stringByAppendingPathComponent:@"Applications"]]) {
        struct stat root;
        if (lstat(path.fileSystemRepresentation, &root) || !S_ISDIR(root.st_mode)) continue;
        NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
        NSNumber *local;
        if (![url getResourceValue:&local forKey:NSURLVolumeIsLocalKey error:nil] || !local.boolValue) continue;
        NSDirectoryEnumerator *walk = [fm enumeratorAtURL:url includingPropertiesForKeys:nil
            options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants
            errorHandler:^BOOL(NSURL * __unused file, NSError * __unused error) { return YES; }];
        unsigned visited = 0;
        for (NSURL *item in walk) {
            if (++visited > 3000 || apps.count >= 256 || !available()) break;
            struct stat info;
            if (lstat(item.fileSystemRepresentation, &info) || info.st_dev != root.st_dev || S_ISLNK(info.st_mode)) {
                [walk skipDescendants];
                continue;
            }
            if (!S_ISDIR(info.st_mode)) continue;
            if ([item.pathExtension.lowercaseString isEqualToString:@"app"]) {
                [apps addObject:item.path];
                [walk skipDescendants];
            } else if (walk.level >= 8) [walk skipDescendants];
        }
    }
    return apps.array;
}

static NSArray<NSString *> *settings(BOOL legacy) {
    NSArray *dirs = legacy ? @[@"/System/Library/PreferencePanes"] : @[
        @"/System/Applications/System Settings.app/Contents/PlugIns",
        @"/System/Library/ExtensionKit/Extensions"
    ];
    NSMutableArray *panes = [NSMutableArray array];
    for (NSString *dir in dirs) {
        for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
            if (![entry.pathExtension isEqualToString:(legacy ? @"prefPane" : @"appex")]) continue;
            NSString *path = [dir stringByAppendingPathComponent:entry];
            if (!legacy) {
                NSURL *plist = [NSURL fileURLWithPath:[path stringByAppendingPathComponent:@"Contents/Info.plist"]];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:plist error:nil];
                NSString *point = info[@"EXAppExtensionAttributes"][@"EXExtensionPointIdentifier"];
                if (![point isEqualToString:@"com.apple.Settings.extension.ui"] &&
                    ![point isEqualToString:@"com.apple.extensionkit.app-extension-settings"]) continue;
            }
            [panes addObject:path];
        }
    }
    return panes;
}

// Use Dock preferences only to order paths already found by the bounded walk.
static NSArray<NSString *> *favorites(NSArray<NSString *> *apps) {
    NSDictionary *prefs = [NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.apple.dock"];
    NSMutableSet *names = [NSMutableSet setWithArray:@[@"Finder.app", @"System Settings.app", @"Safari.app"]];
    for (NSDictionary *tile in prefs[@"persistent-apps"]) {
        NSString *s = tile[@"tile-data"][@"file-data"][@"_CFURLString"];
        if (![s isKindOfClass:NSString.class]) continue;
        NSURL *url = [NSURL URLWithString:s];
        if (url.isFileURL && url.lastPathComponent) [names addObject:url.lastPathComponent];
    }
    NSMutableArray *first = [NSMutableArray array];
    for (NSString *app in apps) if ([names containsObject:app.lastPathComponent]) [first addObject:app];
    return first;
}

// iconForFile: alone returns a lazy NSImage. A bitmap draw forces the requested size.
static BOOL draw(NSImage *image, NSInteger size) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:size * 4 bitsPerPixel:32];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!image || !ctx || !rep.bitmapData) return NO;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = ctx;
    [image drawInRect:NSMakeRect(0, 0, size, size) fromRect:NSZeroRect
            operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    const uint8_t *pixels = rep.bitmapData;
    for (NSInteger i = 0; i < size * size; ++i) if (pixels[4 * i + 3] > 100) return YES;
    return NO;
}

// The system can switch appearance in the middle of a long software-rendered
// pass. Give AppKit a chance to process pending changes without starting a
// resident application or waiting for an event.
typedef struct { ino_t index; BOOL dark; } IconState;
static IconState currentState(void) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
    NSString *match = [NSAppearance.currentDrawingAppearance
        bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return (IconState){cacheIndex(), [match isEqualToString:NSAppearanceNameDarkAqua]};
}

static BOOL changed(IconState before, IconState after) {
    return (after.index && before.index != after.index) || before.dark != after.dark;
}

// Targets are either existing application/system paths or UTTypes, never user files.
static IconState prepare(NSArray *targets, NSArray<NSNumber *> *sizes, IconState state) {
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    for (id target in targets) @autoreleasepool {
        if (!available()) return state;
        NSImage *image = [target isKindOfClass:NSString.class] ?
            [ws iconForFile:target] : [ws iconForContentType:target];
        // Reuse the lazy image across sizes. A cache hit needs no extra timer
        // delay, but give interactive clients a turn after expensive renders.
        for (NSNumber *size in sizes) @autoreleasepool {
            if (!available()) return state;
            double start = now();
            ++draws;
            if (!draw(image, size.integerValue)) ++empty;
            if (draws % 12 == 0) {
                // A multi-size group may span hundreds of requests. Stop early
                // if login has replaced the index and the group must restart.
                IconState current = currentState();
                if (changed(state, current)) return current;
                if (now() - start > 0.050) usleep(6000);
            }
        }
    }
    return currentState();
}

int main(void) {
    @autoreleasepool {
        if (geteuid() == 0) return 1;
        double start = now();
        // At cold login other apps can queue a minute of work ahead of us.
        // Keep a single request outstanding and bound the entire run, including retries.
        deadline = start + 195;
        NSArray *apps = applications();
        NSArray *first = favorites(apps);
        NSMutableArray *others = [apps mutableCopy];
        [others removeObjectsInArray:first];
        NSArray *panes = settings(NO);
        NSMutableOrderedSet *types = [NSMutableOrderedSet orderedSetWithArray:@[
            UTTypeFolder, UTTypeData, UTTypeApplicationBundle, @"/Applications",
            @"/System/Applications/Utilities", @"/Users", NSHomeDirectory()]];
        for (NSString *ext in [@"txt rtf md pdf docx xlsx pptx pages numbers key csv png jpg heic gif webp svg mp4 mov mp3 m4a wav zip gz dmg pkg plist json html" componentsSeparatedByString:@" "]) {
            UTType *type = [UTType typeWithFilenameExtension:ext];
            if (type) [types addObject:type];
        }
        NSArray *legacy = settings(YES);
        // Finish the Dock, Settings sidebar, desktop and app grid first.
        // On Tahoe at 1x, 20 and 24 share a bucket. The 16, 32, 48, 64 and
        // 128 pixel requests can each require another software render.
        NSArray *groups = @[
            @[first, @[@64]], @[panes, @[@20]], @[first, @[@128]], @[types.array, @[@64]],
            @[others, @[@64, @128]], @[first, @[@24, @16, @32, @48]],
            @[others, @[@24]], @[types.array, @[@16, @24, @32, @48, @128]],
            @[panes, @[@16, @32, @48, @64, @128]],
            @[others, @[@16, @32, @48]], @[legacy, @[@32, @16]]
        ];
        NSUInteger expected = 0;
        for (NSArray *group in groups) expected += [group[0] count] * [group[1] count];
        IconState state = currentState();
        unsigned discarded = 0, resets = 0;
        for (NSUInteger i = 0; i < groups.count && available();) {
            NSArray *group = groups[i++];
            IconState current = prepare(group[0], group[1], state);
            if (changed(state, current)) {
                state = current;
                discarded = draws;
                if (++resets > 1) break;
                i = 0;
            }
        }
        unsigned completed = draws - discarded;
        BOOL limited = completed != expected;
        printf("%lld apps=%lu priority=%lu settings=%lu legacy=%lu types_and_folders=%lu "
               "draws=%u empty=%u elapsed=%.2fs limited=%d completed=%u expected=%lu resets=%u\n",
               (long long)time(NULL), (unsigned long)apps.count, (unsigned long)first.count,
               (unsigned long)panes.count, (unsigned long)legacy.count, (unsigned long)types.count,
               draws, empty, now() - start, limited, completed, (unsigned long)expected, resets);
        return limited ? 3 : (empty ? 2 : 0);
    }
}
