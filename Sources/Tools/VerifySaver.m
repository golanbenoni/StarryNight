#import <AppKit/AppKit.h>
#import <ScreenSaver/ScreenSaver.h>
#import <MetalKit/MetalKit.h>
#include <math.h>

static MTKView *findCanvas(NSView *view) {
    if ([view isKindOfClass:MTKView.class]) return (MTKView *)view;
    for (NSView *child in view.subviews) {
        MTKView *canvas = findCanvas(child);
        if (canvas) return canvas;
    }
    return nil;
}

static NSArray<NSView *> *descendants(NSView *view) {
    NSMutableArray<NSView *> *result = [NSMutableArray arrayWithObject:view];
    for (NSView *child in view.subviews) [result addObjectsFromArray:descendants(child)];
    return result;
}

static BOOL verifyHostFrameRate(Class principal, NSInteger requestedRate) {
    ScreenSaverView *previewFlagged = [[principal alloc] initWithFrame:NSMakeRect(0, 0, 960, 600) isPreview:YES];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:previewFlagged.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = previewFlagged;
    [previewFlagged layoutSubtreeIfNeeded];
    MTKView *canvas = findCanvas(previewFlagged);
    if (!canvas || canvas.preferredFramesPerSecond != requestedRate) {
        fprintf(stderr, "Full-size preview-flagged host did not honor requested frame rate\n"); return NO;
    }
    [window setContentSize:NSMakeSize(320, 180)];
    [previewFlagged layoutSubtreeIfNeeded];
    for (NSView *child in descendants(previewFlagged)) [child layoutSubtreeIfNeeded];
    if (canvas.preferredFramesPerSecond != MIN(30, requestedRate)) {
        fprintf(stderr, "Small host thumbnail was not capped at 30fps\n"); return NO;
    }
    [window setContentSize:NSMakeSize(960, 600)];
    [previewFlagged layoutSubtreeIfNeeded];
    for (NSView *child in descendants(previewFlagged)) [child layoutSubtreeIfNeeded];
    CGFloat scale = window.backingScaleFactor;
    if (canvas.preferredFramesPerSecond != requestedRate ||
        fabs(canvas.drawableSize.width - canvas.bounds.size.width * scale) > 1 ||
        fabs(canvas.drawableSize.height - canvas.bounds.size.height * scale) > 1) {
        fprintf(stderr, "Resized host did not restore frame rate and native Retina resolution\n"); return NO;
    }
    [previewFlagged stopAnimation];
    [window orderOut:nil];
    printf("Host pacing: large preview-flagged saver %ldfps, thumbnail <=30fps, resize and native resolution passed.\n", (long)requestedRate);
    return YES;
}

static BOOL verifyOptions(NSWindow *sheet) {
    NSScrollView *scroll = nil;
    NSButton *done = nil;
    for (NSView *child in descendants(sheet.contentView)) {
        if ([child isKindOfClass:NSScrollView.class]) scroll = (NSScrollView *)child;
        if ([child isKindOfClass:NSButton.class] && [((NSButton *)child).title isEqualToString:@"Done"]) done = (NSButton *)child;
    }
    NSView *document = scroll.documentView;
    if (!document || !done || document.frame.size.height <= scroll.contentView.bounds.size.height) {
        fprintf(stderr, "Options need a scrolling document and a separate Done button\n"); return NO;
    }
    NSMutableSet<NSString *> *titles = [NSMutableSet set];
    NSButton *care = nil, *rotate = nil, *black = nil;
    NSUInteger controls = 0;
    for (NSView *child in descendants(document)) {
        if ([child isKindOfClass:NSButton.class]) {
            NSButton *button = (NSButton *)child;
            [titles addObject:button.title];
            if ([button.title isEqualToString:@"Enable Display Care"]) care = button;
            if ([button.title isEqualToString:@"Rotate scenes every 10 minutes"]) rotate = button;
            if ([button.title isEqualToString:@"Fade to black after 20 minutes"]) black = button;
        }
        if (![child isKindOfClass:NSButton.class] && ![child isKindOfClass:NSSlider.class]) continue;
        NSRect target = [child convertRect:child.bounds toView:document];
        [document scrollRectToVisible:target];
        [scroll reflectScrolledClipView:scroll.contentView];
        NSRect visible = NSIntersectionRect(document.visibleRect, target);
        if (target.size.height <= 0 || visible.size.height < target.size.height - 1 || visible.size.width < target.size.width - 1) {
            fprintf(stderr, "An options control cannot be fully reached by scrolling\n"); return NO;
        }
        controls++;
    }
    for (NSString *title in @[@"Alpine Lake", @"Desert Dunes", @"Moonlit Coast", @"Legacy Starry Night", @"Starlight City", @"Starship · TNG", @"The Prancing Pony", @"Narnia · Lantern Waste", @"Back to the Future", @"Enable Display Care", @"Rotate scenes every 10 minutes", @"Fade to black after 20 minutes", @"Reset to defaults"]) {
        if (![titles containsObject:title]) {
            fprintf(stderr, "Missing screen saver option: %s\n", title.UTF8String); return NO;
        }
    }
    if (controls != 24) {
        fprintf(stderr, "Expected 24 interactive screen saver options, found %lu\n", (unsigned long)controls); return NO;
    }
    BOOL careEnabled = care.state == NSControlStateValueOn;
    if (rotate.enabled != careEnabled || black.enabled != careEnabled) {
        fprintf(stderr, "Display Care dependent options have inconsistent enabled states\n"); return NO;
    }
    NSRect doneRect = [done convertRect:done.bounds toView:sheet.contentView];
    if (!NSContainsRect(sheet.contentView.bounds, doneRect)) {
        fprintf(stderr, "The options Done button is clipped\n"); return NO;
    }
    printf("Options: all nine scenes and %lu interactive controls reachable by scrolling.\n", (unsigned long)controls);
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) { fprintf(stderr, "Usage: VerifySaver /path/Starry Night.saver\n"); return 2; }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSError *error = nil;
        if (!bundle || ![bundle loadAndReturnError:&error]) {
            fprintf(stderr, "Screen saver bundle did not load: %s\n", error.description.UTF8String);
            return 1;
        }
        Class principal = bundle.principalClass;
        if (![principal isSubclassOfClass:ScreenSaverView.class]) {
            fprintf(stderr, "Missing ScreenSaverView principal class\n"); return 1;
        }
        NSString *preferencePath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Starry Night/Preferences.plist"];
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:preferencePath];
        NSInteger requestedRate = [saved[@"values"][@"preferredFPS"] integerValue] == 30 ? 30 : 60;
        if (!verifyHostFrameRate(principal, requestedRate)) return 1;
        ScreenSaverView *view = [[principal alloc] initWithFrame:NSMakeRect(0, 0, 960, 600) isPreview:NO];
        if (!view) { fprintf(stderr, "Screen saver init failed\n"); return 1; }
        NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.contentView = view;
        [window orderFront:nil];
        [view startAnimation];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2.0];
        while (deadline.timeIntervalSinceNow > 0) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                    beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
        }
        MTKView *canvas = findCanvas(view);
        if (!canvas || !canvas.device || !canvas.delegate || canvas.isPaused || canvas.drawableSize.width < 960) {
            fprintf(stderr, "The loaded screen saver did not create a running full-resolution Metal view\n");
            [view stopAnimation]; [window orderOut:nil]; return 1;
        }
        CGSize pixelSize = canvas.drawableSize;
        NSWindow *sheet = view.configureSheet;
        if (!view.hasConfigureSheet || !sheet || !sheet.contentViewController) {
            fprintf(stderr, "Screen saver options sheet did not load\n");
            [view stopAnimation]; [window orderOut:nil]; return 1;
        }
        [sheet.contentView layoutSubtreeIfNeeded];
        if (!verifyOptions(sheet)) {
            [view stopAnimation]; [window orderOut:nil]; return 1;
        }
        [view stopAnimation];
        if (!canvas.isPaused) { fprintf(stderr, "Screen saver did not stop its Metal timer\n"); return 1; }
        [view startAnimation];
        if (canvas.isPaused) { fprintf(stderr, "Screen saver did not resume its Metal timer\n"); return 1; }
        [view stopAnimation];
        [sheet orderOut:nil];
        [window orderOut:nil];
        printf("Screen saver loaded: %s; Metal %.0f×%.0f; options, stop and resume passed.\n",
               NSStringFromClass(principal).UTF8String, pixelSize.width, pixelSize.height);
        return 0;
    }
}
