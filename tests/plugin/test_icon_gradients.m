// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// xcrun clang -fobjc-arc -framework Foundation tests/plugin/test_icon_gradients.m -o /tmp/test_icon_gradients
// Optional: pipe the output to llvm-as -o /dev/null to validate both rewritten functions.
#import "../../src/metal-plugin/nvmtl_icon_gradients.h"

static NSString *replace(NSString *s, NSString *from, NSString *to) {
    NSCAssert([s containsString:from], @"fixture is missing %@", from);
    return [s stringByReplacingOccurrencesOfString:from withString:to];
}

// Synthetic loops. Keep another phi after each pointer to catch invalid IR
// if reconstruction is inserted before the end of a block's phi group.
static NSString *fixture(BOOL binary) {
    NSString *s =
        @"define internal fastcc <4 x half> @_ZN2RB6Shader8Gradient_KIND(TYP %0, i64 %1, i1 %2, i1 %3) {\n"
         "4:\n"
         "  br i1 %2, label %5, label %13\n"
         "5:\n"
         "  %6 = phi TYP [ %0, %4 ], [ BACK, %5 ]\n"
         "  %7 = phi i32 [ 0, %4 ], [ %12, %5 ]\n"
         "  %8 = bitcast TYP %6 to RAW\n"
         "  %9 = getelementptr inbounds i8, RAW %8, i64 %1\n"
         "  %10 = bitcast RAW %9 to TYP\n"
         "  %11 = ADVANCE\n"
         "  %12 = add i32 %7, 1\n"
         "  br i1 %3, label %5, label %13\n"
         "13:\n"
         "  %14 = phi TYP [ %0, %4 ], [ %11, %5 ]\n"
         "  %15 = phi i32 [ 0, %4 ], [ %12, %5 ]\n"
         "  %16 = load <4 x half>, TYP %14\n"
         "  ret <4 x half> %16\n"
         "}\n";
    s = replace(s, @"KIND", binary ? @"binary" : @"linear");
    s = replace(s, @"BACK", binary ? @"%11" : @"%10");
    s = replace(s, @"ADVANCE", binary ? @"select i1 %2, TYP %10, TYP %6" : @"bitcast RAW %9 to TYP");
    s = replace(s, @"TYP", @"%\"struct.RB::Shader::GradientStop.17\" addrspace(AS)*");
    s = replace(s, @"RAW", @"i8 addrspace(AS)*");
    return replace(s, @"AS", binary ? @"1" : @"2");
}

static void unchanged(NSString *s) {
    NSCAssert([nvmtl_icon_gradients(s) isEqual:s], @"unexpected rewrite of %@", s);
}

int main(void) {
    @autoreleasepool {
        NSString *linear = fixture(NO), *binary = fixture(YES);
        NSString *a = nvmtl_icon_gradients(linear), *b = nvmtl_icon_gradients(binary);
        NSCAssert([a containsString:@"%nv.stop.head = phi i64 [ 0, %4 ], [ %nv.stop.step, %5 ]"], @"linear step");
        NSCAssert([b containsString:@"%nv.stop.next = select i1 %2, i64 %nv.stop.step, i64 %nv.stop.head"], @"select");
        NSCAssert([b containsString:@"%nv.stop.exit = phi i64 [ 0, %4 ], [ %nv.stop.next, %5 ]"], @"selected exit");
        for (NSString *s in @[a, b]) {
            NSCAssert([s containsString:@"%nv.stop.step = add i64 %nv.stop.head, %1"], @"stride");
            NSCAssert([s containsString:@"[ %12, %5 ]\n  %nv.stop.head.base = bitcast"], @"loop phis");
            NSCAssert([s containsString:@"[ %12, %5 ]\n  %nv.stop.exit.base = bitcast"], @"exit phis");
            NSCAssert([s containsString:@"%nv.stop.exit.base, i64 %nv.stop.exit\n  %15 = bitcast"], @"pointer");
            NSCAssert([s containsString:@"%12 = add i32 %6, 1"], @"loop counter use");
            NSCAssert([s containsString:@"* %15\n  ret"], @"exit pointer use");
            unchanged(s);
        }
        unchanged(replace(linear, @"Shader8Gradient", @"OtherFunction"));
        unchanged(replace(linear, @"%0, %4 ], [ %11", @"%6, %4 ], [ %11"));
        unchanged(replace(linear, @"%9 to", @"%8 to"));
        unchanged(replace(binary, @"select i1 %2", @"select i1 true"));
        unchanged(replace(binary, @"%14 = phi", @"%14 = unknown"));
        NSString *both = nvmtl_icon_gradients([linear stringByAppendingString:binary]);
        NSCAssert([both isEqual:[a stringByAppendingString:b]], @"multiple functions");
        puts("%\"struct.RB::Shader::GradientStop.17\" = type { <4 x half> }");
        puts(both.UTF8String);
        fprintf(stderr, "PASS icon gradient loops and fallback cases\n");
    }
    return 0;
}
