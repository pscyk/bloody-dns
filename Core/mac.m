// System hooks that pkg/ui doesn't expose. All in-window UI is drawn by Blood.
#import <AppKit/AppKit.h>
#import <SystemConfiguration/SystemConfiguration.h>
#include <stdint.h>

typedef uint64_t (*Callback)(const uint8_t *, size_t, uint8_t *, size_t);
static Callback request;
static NSStatusItem *item;
static SCDynamicStoreRef store;
static uint32_t signals;

@interface BloodyDNSItem : NSObject
@end
@implementation BloodyDNSItem
- (void)open:(id)sender {
    signals |= 1;
    [NSApp activateIgnoringOtherApps:YES];
}
@end
static BloodyDNSItem *target;

static void changed(SCDynamicStoreRef source, CFArrayRef keys, void *info) {
    signals |= 2;
}

void bd_connect(uint64_t address) {
    request = (Callback)(uintptr_t)address;
    target = [BloodyDNSItem new];
    item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    item.button.target = target;
    item.button.action = @selector(open:);
    item.button.image = [NSImage imageWithSystemSymbolName:@"network" accessibilityDescription:@"Open Bloody DNS"];
    item.button.toolTip = @"Open Bloody DNS";
    store = SCDynamicStoreCreate(NULL, CFSTR("Bloody DNS"), changed, NULL);
    if (store) {
        NSArray *keys = @[@"State:/Network/Global/.*", @"Setup:/Network/Service/.*", @"Setup:/Network/Global/.*"];
        SCDynamicStoreSetNotificationKeys(store, NULL, (__bridge CFArrayRef)keys);
        SCDynamicStoreSetDispatchQueue(store, dispatch_get_main_queue());
    }
}

void bd_attention(uint32_t value) {
    item.button.image = [NSImage imageWithSystemSymbolName:value ? @"exclamationmark.circle" : @"network"
                                 accessibilityDescription:@"Open Bloody DNS"];
    item.button.toolTip = value ? @"Bloody DNS • Review changed connections" : @"Open Bloody DNS";
}

uint32_t bd_signals(void) {
    uint32_t result = signals;
    signals = 0;
    return result;
}

uint64_t bd_call(const uint8_t *input, size_t len, uint8_t *output, size_t capacity) {
    return request ? request(input, len, output, capacity) : 0;
}

void bd_settings(void) {
    NSURL *settings = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.apple.systempreferences"];
    if (settings) {
        [NSWorkspace.sharedWorkspace openApplicationAtURL:settings
            configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:nil];
    }
}
