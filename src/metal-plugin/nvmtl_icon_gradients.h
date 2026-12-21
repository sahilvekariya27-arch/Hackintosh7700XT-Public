// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once
#import <Foundation/Foundation.h>

// RenderBox searches a gradient by advancing a pointer in a loop. The AIR
// translator loses the base of that pointer at the loop and exit phis and
// substitutes zero for the half-precision colour loads. Carry a byte offset
// through both joins instead. The seed, stride and selection all come from
// the original IR. Accept only the linear and binary searches we can prove
// have a single base. No guessed stop sizes or register numbers.
static NSArray<NSString *> *nvmtl_icon_match(NSString *line, NSString *pattern) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (!m || m.range.length != line.length) return nil;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSUInteger i = 1; i < m.numberOfRanges; ++i)
        [parts addObject:[line substringWithRange:[m rangeAtIndex:i]]];
    return parts;
}

static NSString *nvmtl_icon_gradient_loop(NSString *fn) {
    if ([fn containsString:@"%nv.stop."]) return fn;
    NSMutableArray<NSString *> *lines = [[fn componentsSeparatedByString:@"\n"] mutableCopy];
    NSMutableDictionary<NSString *, NSNumber *> *defs = [NSMutableDictionary dictionary];
    NSMutableArray<NSArray *> *phis = [NSMutableArray array];
    for (NSUInteger i = 0; i < lines.count; ++i) {
        NSString *line = lines[i];
        if (![line hasPrefix:@"  %"]) continue;
        NSRange split = [line rangeOfString:@" = "];
        if (split.location == NSNotFound) continue;
        defs[[line substringWithRange:NSMakeRange(2, split.location - 2)]] = @(i);
        if (![line containsString:@" = phi %\"struct.RB::Shader::GradientStop."]) continue;
        NSArray *phi = nvmtl_icon_match(line,
            @"  (%[0-9]+) = phi (%\"struct\\.RB::Shader::GradientStop\\.[0-9]+\" addrspace\\(([12])\\)\\*) "
             "\\[ (%[0-9]+), (%[0-9]+) \\], \\[ (%[0-9]+), (%[0-9]+) \\]");
        if (!phi) return fn;
        [phis addObject:phi];
    }
    if (phis.count != 2) return fn;
    NSArray *loop = phis[0], *exit = phis[1];
    if (![loop[1] isEqual:exit[1]] || ![loop[3] isEqual:exit[3]]) return fn;
    NSString *type = loop[1], *base = loop[3];
    NSString *raw = [NSString stringWithFormat:@"i8 addrspace(%@)*", loop[2]];
    NSString *back = loop[5], *advance = back, *condition = nil;
    if (!defs[back] || !defs[exit[5]]) return fn;
    NSUInteger backLine = defs[back].unsignedIntegerValue;
    if ([loop[2] isEqual:@"1"]) {
        // Binary search. Only advance when the comparison succeeds.
        if (![back isEqual:exit[5]]) return fn;
        NSString *t = [NSRegularExpression escapedPatternForString:type];
        NSArray *sel = nvmtl_icon_match(lines[backLine], [NSString stringWithFormat:
            @"  %@ = select i1 (%%[0-9]+), %@ (%%[0-9]+), %@ %@", back, t, t, loop[0]]);
        if (!sel) return fn;
        condition = sel[0];
        advance = sel[1];
    }
    if (!defs[advance]) return fn;
    NSString *escaped = [NSRegularExpression escapedPatternForString:raw];
    NSArray *cast = nvmtl_icon_match(lines[defs[advance].unsignedIntegerValue], [NSString stringWithFormat:
        @"  %@ = bitcast %@ (%%[0-9]+) to %@", advance, escaped, [NSRegularExpression escapedPatternForString:type]]);
    if (!cast || !defs[cast[0]]) return fn;
    if (!condition && ![lines[defs[exit[5]].unsignedIntegerValue] isEqual:[NSString stringWithFormat:
        @"  %@ = bitcast %@ %@ to %@", exit[5], raw, cast[0], type]]) return fn;
    NSUInteger stepLine = defs[cast[0]].unsignedIntegerValue;
    NSArray *gep = nvmtl_icon_match(lines[stepLine], [NSString stringWithFormat:
        @"  %@ = getelementptr inbounds i8, %@ (%%[0-9]+), i64 (%%[0-9]+)", cast[0], escaped]);
    if (!gep || !defs[gep[0]] || ![lines[defs[gep[0]].unsignedIntegerValue] isEqual:
        [NSString stringWithFormat:@"  %@ = bitcast %@ %@ to %@", gep[0], type, loop[0], raw]]) return fn;
    if (stepLine <= defs[loop[0]].unsignedIntegerValue || stepLine >= backLine ||
        backLine >= defs[exit[0]].unsignedIntegerValue) return fn;
    lines[stepLine] = [NSString stringWithFormat:@"  %%nv.stop.step = add i64 %%nv.stop.head, %@\n%@", gep[1], lines[stepLine]];
    // Retain the original select in case there is a second pointer user.
    if (condition) lines[backLine] = [lines[backLine] stringByAppendingFormat:
        @"\n  %%nv.stop.next = select i1 %@, i64 %%nv.stop.step, i64 %%nv.stop.head", condition];
    NSMutableDictionary<NSString *, NSString *> *renumber = nil;
    for (NSArray *phi in phis) {
        NSString *offset = phi == loop ? @"%nv.stop.head" : @"%nv.stop.exit";
        NSUInteger i = defs[phi[0]].unsignedIntegerValue;
        lines[i] = [NSString stringWithFormat:@"  %@ = phi i64 [ 0, %@ ], [ %@, %@ ]",
                    offset, phi[4], condition ? @"%nv.stop.next" : @"%nv.stop.step", phi[6]];
        // Reconstruct after the last phi. LLVM also requires unnamed SSA
        // definitions in numeric order, so rotate the IDs we move past.
        NSString *slot = phi[0];
        while (i + 1 < lines.count && [lines[i+1] hasPrefix:@"  %"] && [lines[i+1] containsString:@" = phi "]) {
            NSArray *next = nvmtl_icon_match(lines[++i], @"  (%[0-9]+) = phi .*");
            if (!next) continue;
            if (!renumber) renumber = [NSMutableDictionary dictionary];
            renumber[next[0]] = slot;
            slot = next[0];
        }
        if (![slot isEqual:phi[0]]) renumber[phi[0]] = slot;
        lines[i] = [lines[i] stringByAppendingFormat:
            @"\n  %@.base = bitcast %@ %@ to %@\n  %@.ptr = getelementptr i8, %@ %@.base, i64 %@\n  %@ = bitcast %@ %@.ptr to %@",
            offset, type, base, raw, offset, raw, offset, offset, phi[0], raw, offset, type];
    }
    NSString *result = [lines componentsJoinedByString:@"\n"];
    if (!renumber) return result;
    NSRegularExpression *ids = [NSRegularExpression regularExpressionWithPattern:
        @"%[0-9]+(?![-a-zA-Z0-9$._])" options:0 error:NULL];
    NSMutableString *ordered = [result mutableCopy];
    for (NSTextCheckingResult *m in [[ids matchesInString:result options:0 range:NSMakeRange(0, result.length)] reverseObjectEnumerator]) {
        NSString *replacement = renumber[[result substringWithRange:m.range]];
        if (replacement) [ordered replaceCharactersInRange:m.range withString:replacement];
    }
    return [ordered copy];
}

static NSString *nvmtl_icon_gradients(NSString *air) {
    if (![air containsString:@" = phi %\"struct.RB::Shader::GradientStop."]) return air;
    NSRegularExpression *functions = [NSRegularExpression regularExpressionWithPattern:
        @"^define internal fastcc <4 x half> @_ZN2RB6Shader8Gradient[^\\n]*\\n[\\s\\S]*?^\\}"
        options:NSRegularExpressionAnchorsMatchLines error:NULL];
    NSMutableString *changed = nil;
    for (NSTextCheckingResult *m in [[functions matchesInString:air options:0 range:NSMakeRange(0,air.length)] reverseObjectEnumerator]) {
        NSString *fn = [air substringWithRange:m.range];
        NSString *fixed = nvmtl_icon_gradient_loop(fn);
        if (fixed == fn) continue;
        if (!changed) changed = [air mutableCopy];
        [changed replaceCharactersInRange:m.range withString:fixed];
    }
    return changed ? [changed copy] : air;
}
