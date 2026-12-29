// key: a real key press through the window server, for scenarios about what macOS itself does with it.
//   key previous-space <pid>   ⌃← (Mission Control's "Move left a space"), as a three-finger swipe to the right does:
//                        from <pid>'s full-screen window's Space to the desktop beside it (#1275); prints "space changed"
//                        once that window is off screen, or "no space change" and exits 3
//   key next-window <pid>      ⌘` (macOS's "Move focus to next window"), with <pid> in front: AppKit moves the keyboard to
//                        <pid>'s next window in its cycle (#1051); prints "pressed", or what is in front and exits 3
//   key previous-app <pid>     ⌘⇥, as a hand switches back to the app it was in: brings <pid> forward if it was the app
//                        before the one in front (#1280); prints "front" once <pid> is the frontmost app, or what is in
//                        front instead and exits 3
//   key little-window <pid>    ⌥⌘N (New Little Window from any app), with another app than <pid> in front (#607); prints
//                        "pressed", or that <pid> is in front and exits 3
//   key slow-swipe <pid>       three fingers swiped slowly up a trackpad to half way into Mission Control, and back down, as
//                        the trackpad reports it, with <pid> in front (#2810); prints "swiped" once Mission Control is
//                        gone, or what is in front, or that it is still up, and exits 3
// Built by scripts/scenario.sh's `space`, `app` and `window` lines.
#import <AppKit/AppKit.h>

/// Whether <pid> has a window on screen that covers most of a display: its full-screen window (its Picture in Picture
/// window shows on every Space).
static BOOL BigWindowOnScreen(pid_t pid) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                               kCGNullWindowID));
  for (NSDictionary* w in list) {
    if ([w[(id)kCGWindowOwnerPID] intValue] != pid || [w[(id)kCGWindowLayer] intValue] != 0) continue;
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
    for (NSScreen* s in NSScreen.screens) {
      if (r.size.width * r.size.height >= 0.6 * s.frame.size.width * s.frame.size.height) return YES;
    }
  }
  return NO;
}

/// Keys pressed and let go in order through the window server, with `flags` held on each (`flags[i]`).
static void Press(int n, const CGKeyCode* keys, const bool* downs, const CGEventFlags* flags) {
  CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
  for (int i = 0; i < n; i++) {
    CGEventRef e = CGEventCreateKeyboardEvent(source, keys[i], downs[i]);
    CGEventSetFlags(e, flags[i]);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    usleep(40000);
  }
  if (source) CFRelease(source);
}

/// Whether Mission Control's own window spans a display: the Dock's on layer 18, or WindowManager's on 19 from macOS 27
/// (WindowCoverage.missionControlShowing).
static BOOL MissionControlUp(void) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
  for (NSDictionary* w in list) {
    NSString* owner = w[(id)kCGWindowOwnerName];
    int layer = [w[(id)kCGWindowLayer] intValue];
    if (([owner isEqualToString:@"Dock"] && layer == 18) || ([owner isEqualToString:@"WindowManager"] && layer == 19)) return YES;
  }
  return NO;
}

/// One report of a three-finger swipe up or down: how far it is (1 is all the way into Mission Control) and its phase (1 it
/// begins, 2 it moves, 8 it is given up). CGEvent has no names for these fields; they are what a trackpad's events hold.
static void Swipe(double far, int phase) {
  CGEventRef gesture = CGEventCreate(NULL), swipe = CGEventCreate(NULL);
  union { uint32_t bits; float value; } vertical = {.bits = 2}, offset = {.value = (float)far};
  CGEventSetDoubleValueField(gesture, (CGEventField)55, 29);
  CGEventSetDoubleValueField(gesture, (CGEventField)41, 33231);
  CGEventSetDoubleValueField(swipe, (CGEventField)55, 30);
  CGEventSetDoubleValueField(swipe, (CGEventField)41, 33231);
  CGEventSetDoubleValueField(swipe, (CGEventField)110, 23);
  CGEventSetDoubleValueField(swipe, (CGEventField)132, phase);
  CGEventSetDoubleValueField(swipe, (CGEventField)134, phase);
  CGEventSetDoubleValueField(swipe, (CGEventField)124, far);
  CGEventSetIntegerValueField(swipe, (CGEventField)135, offset.bits);
  CGEventSetDoubleValueField(swipe, (CGEventField)119, vertical.value);
  CGEventSetDoubleValueField(swipe, (CGEventField)139, vertical.value);
  CGEventSetDoubleValueField(swipe, (CGEventField)123, 2);
  CGEventSetDoubleValueField(swipe, (CGEventField)165, 2);
  CGEventPost(kCGSessionEventTap, swipe);
  CGEventPost(kCGSessionEventTap, gesture);
  CFRelease(swipe);
  CFRelease(gesture);
}

static BOOL InFront(pid_t pid) {
  return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 3 || (strcmp(argv[1], "previous-space") != 0 && strcmp(argv[1], "previous-app") != 0
                     && strcmp(argv[1], "next-window") != 0 && strcmp(argv[1], "slow-swipe") != 0
                     && strcmp(argv[1], "little-window") != 0)) {
      fprintf(stderr, "usage: key previous-space|previous-app|next-window|little-window|slow-swipe <pid>\n");
      return 2;
    }
    pid_t pid = atoi(argv[2]);
    if (strcmp(argv[1], "slow-swipe") == 0) {
      if (!InFront(pid)) {
        NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
        printf("not front: %s (pid %d) is\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier);
        return 3;
      }
      const int frames = 120;
      Swipe(0.002, 1);
      for (int i = 1; i <= frames; i++) {
        usleep(16666);
        double way = (double)i / frames;
        Swipe(fmax(0.002, way < 0.5 ? way : 1 - way), 2);
      }
      // macOS now and then misses the end of a swipe and stays in Mission Control, so the end is sent until it is gone.
      for (int i = 0; i < 20; i++) {
        Swipe(0.002, 8);
        usleep(300000);
        if (!MissionControlUp()) {
          printf("swiped\n");
          return 0;
        }
      }
      printf("Mission Control is still up after the swipe\n");
      return 3;
    }
    if (strcmp(argv[1], "next-window") == 0) {
      if (!InFront(pid)) {
        NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
        printf("not front: %s (pid %d) is\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier);
        return 3;
      }
      // Command held around the key above tab (50 on every layout: the shortcut is stored by key code), as a keyboard sends them.
      CGKeyCode keys[4] = {55, 50, 50, 55};
      bool downs[4] = {true, true, false, false};
      CGEventFlags flags[4] = {kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, 0};
      Press(4, keys, downs, flags);
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
      printf("pressed\n");
      return 0;
    }
    if (strcmp(argv[1], "little-window") == 0) {
      if (InFront(pid)) { printf("in front: pid %d, the shortcut is pressed in another app\n", pid); return 3; }
      // Option and Command held around the N, as a keyboard sends them (58: left option, 55: left command, 45: N on a US layout).
      const CGEventFlags both = kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
      CGKeyCode keys[6] = {58, 55, 45, 45, 55, 58};
      bool downs[6] = {true, true, true, false, false, false};
      CGEventFlags flags[6] = {kCGEventFlagMaskAlternate, both, both, both, kCGEventFlagMaskAlternate, 0};
      Press(6, keys, downs, flags);
      printf("pressed\n");
      return 0;
    }
    if (strcmp(argv[1], "previous-app") == 0) {
      // macOS leaves a menu bar app out of ⌘⇥'s list. With one in front (its window was on the desktop the Space change
      // showed), the first app listed is the copy and ⌘⇥ goes to the one after it.
      NSRunningApplication* before = NSWorkspace.sharedWorkspace.frontmostApplication;
      if (before && before.activationPolicy != NSApplicationActivationPolicyRegular) {
        printf("%s (pid %d) is in front, a menu bar app that ⌘⇥ leaves out: close its window and run this again\n",
               before.localizedName.UTF8String ?: "an app", before.processIdentifier);
        return 3;
      }
      // Command held around the tab, as a keyboard sends them (55: left command, 48: tab).
      CGKeyCode keys[4] = {55, 48, 48, 55};
      bool downs[4] = {true, true, false, false};
      CGEventFlags flags[4] = {kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, 0};
      Press(4, keys, downs, flags);
      // The workspace learns of the change through the run loop.
      for (int i = 0; i < 60 && !InFront(pid); i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      if (InFront(pid)) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; printf("front\n"); return 0; }
      NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
      printf("not front: %s (pid %d) is\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier);
      return 3;
    }
    if (!BigWindowOnScreen(pid)) { printf("no space change: pid %d has no full-screen window on screen to leave\n", pid); return 3; }
    // Control held around the arrow, as a keyboard sends them: the window server reads Mission Control's shortcut from
    // the modifier state, not from flags set on the arrow alone (59: left control, 123: the left arrow).
    CGKeyCode keys[4] = {59, 123, 123, 59};
    bool downs[4] = {true, true, false, false};
    CGEventFlags arrow = kCGEventFlagMaskControl | kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad;
    CGEventFlags flags[4] = {kCGEventFlagMaskControl, arrow, arrow, 0};
    Press(4, keys, downs, flags);
    BOOL changed = NO;
    for (int i = 0; i < 60 && !(changed = !BigWindowOnScreen(pid)); i++) usleep(50000);
    // The Space's slide: what is on the desktop is only in front once it has settled.
    if (changed) { usleep(800000); printf("space changed\n"); return 0; }
    printf("no space change%s\n", AXIsProcessTrusted() ? "" : "; no Accessibility permission to post keys");
    return 3;
  }
}
