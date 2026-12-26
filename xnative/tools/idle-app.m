#import <Cocoa/Cocoa.h>
int main(int argc,char **argv) { @autoreleasepool {
  if (argc<2 || argc>3) return 1;
  NSArray *apps=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.xasr.input.native"];
  if (!apps.count) return 8;
  if (apps.count!=1) return 9;
  NSRunningApplication *app=apps.firstObject;
  NSLog(@"%@ pid=%d active=%d",app.bundleURL,app.processIdentifier,app.active);
  if (![app.bundleURL.path isEqualToString:[NSString stringWithUTF8String:argv[1]]]) return 9;
  NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
  if(!windows.count) return 10;
  BOOL busy=app.active;
  for(NSDictionary *w in windows) if([w[@"kCGWindowOwnerPID"] intValue]==app.processIdentifier) {
     NSDictionary *b=w[@"kCGWindowBounds"];
     NSLog(@"window w=%@ h=%@ level=%@",b[@"Width"],b[@"Height"],w[@"kCGWindowLayer"]);
     if([b[@"Height"] intValue]>36 && !([b[@"Height"] intValue]==526 && [b[@"Width"] intValue]==774 && [w[@"kCGWindowLayer"] intValue]==0)) busy=YES;
  }
  if (busy) return 11;
  if(argc==3 && !strcmp(argv[2],"--terminate-if-idle")){
     if(![app terminate]) return 12;
     for(int i=0; i<50 && !app.terminated; i++)
       [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
     if(!app.terminated) return 13;
  }
  return 0;
} }
