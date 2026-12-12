#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>

int main(int argc, const char *argv[]) {
  (void)argc;
  (void)argv;
  @autoreleasepool {
    NSBundle *mainBundle = [NSBundle mainBundle];
    NSString *connectionName =
        [mainBundle objectForInfoDictionaryKey:@"InputMethodConnectionName"];
    if (!connectionName.length) {
      connectionName = @"VaramozhiKeyboard_Connection";
    }
    IMKServer *server = [[IMKServer alloc] initWithName:connectionName
                                       bundleIdentifier:mainBundle.bundleIdentifier];
    if (!server) {
      NSLog(@"Varamozhi Keyboard: failed to initialize IMKServer");
      return 1;
    }
    [[NSApplication sharedApplication] run];
    (void)server;
  }
  return 0;
}
