// logout: asks an app to quit as a logout does, with the quit Apple Event and its reason, and prints the answer. An app
// that answers "canceled by the user" (-128) stops the logout or restart, even when it quits by itself a moment later
// (#2902). Nothing logs out: the event goes to that one app.
//   logout <pid>   prints "logout: quits" when the app agrees, or its answer and exits 3
// Built by scripts/scenario.sh for `app logout`.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: logout <pid>\n"); return 2; }
    NSAppleEventDescriptor* app = [NSAppleEventDescriptor descriptorWithProcessIdentifier:atoi(argv[1])];
    // Never a permission question on screen: a Mac that would ask says so here instead.
    OSStatus allowed = AEDeterminePermissionToAutomateTarget(app.aeDesc, kCoreEventClass, kAEQuitApplication, false);
    if (allowed != noErr) { printf("logout: not allowed to send the quit event (%d)\n", (int)allowed); return 2; }
    NSAppleEventDescriptor* quit = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEQuitApplication
        targetDescriptor:app returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    NSAppleEventDescriptor* why = [NSAppleEventDescriptor descriptorWithEnumCode:kAELogOut];
    [quit setAttributeDescriptor:why forKeyword:kAEQuitReason];
    [quit setParamDescriptor:why forKeyword:kAEQuitReason];
    NSError* error = nil;
    NSAppleEventDescriptor* reply = [quit sendEventWithOptions:NSAppleEventSendWaitForReply | NSAppleEventSendNeverInteract
                                                       timeout:20 error:&error];
    long code = error ? error.code : [reply paramDescriptorForKeyword:keyErrorNumber].int32Value;
    if (code != noErr) { printf("logout: stopped, the app answered %ld\n", code); return 3; }
    printf("logout: quits\n");
    return 0;
  }
}
