#import "AppDelegate.h"

@interface AppDelegate ()
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
    NSString *mainId = [bundleId stringByReplacingOccurrencesOfString:@".Launcher" withString:@""];
    if (mainId.length > 0 && [NSRunningApplication runningApplicationsWithBundleIdentifier:mainId].count > 0) {
        [NSApp terminate:self];
        return;
    }

    // Launcher.app lives at BLEUnlock.app/Contents/Library/LoginItems/Launcher.app (4 levels deep).
    NSURL *launcherBundleURL = [[NSBundle mainBundle] bundleURL];
    NSURL *mainBundleURL = [[[[launcherBundleURL URLByDeletingLastPathComponent]
                              URLByDeletingLastPathComponent]
                             URLByDeletingLastPathComponent]
                            URLByDeletingLastPathComponent];
    if (mainBundleURL == nil ||
        ![[mainBundleURL pathExtension].lowercaseString isEqualToString:@"app"] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:mainBundleURL.path]) {
        NSLog(@"Failed to locate main app bundle from launcher path: %@", launcherBundleURL.path);
        [NSApp terminate:self];
        return;
    }
    [[NSWorkspace sharedWorkspace] openURL:mainBundleURL];
    [NSApp terminate:self];
}

- (void)applicationWillTerminate:(NSNotification *)aNotification {
}

@end
