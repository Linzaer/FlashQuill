#import <AppKit/AppKit.h>
void mac_start(const char *);
void mac_show_controls(void);
@interface XAApplication : NSObject <NSApplicationDelegate>
@property(copy) NSString *test;
@end
@implementation XAApplication
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    mac_start(self.test.UTF8String);
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    mac_show_controls();
    return YES;
}
@end

void xa_run_app(const char *test) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) XAApplication *delegate = [XAApplication new];
        delegate.test = [NSString stringWithUTF8String:test];
        app.delegate = delegate;
        [app run];
    }
}
