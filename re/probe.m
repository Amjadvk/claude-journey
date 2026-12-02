#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
int main(void) {
  @autoreleasepool {
    dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW);
    NSArray *names = @[@"WallpaperIDXPC",@"WallpaperChoiceIDXPC",@"WallpaperChoiceIDsXPC",@"WallpaperContentTypeSetXPC",
      @"WallpaperSettingsViewModelsXPC",@"WallpaperRemoteContextXPC",@"WallpaperSnapshotXPC",@"WallpaperUpdateRequestXPC",
      @"WallpaperCreationRequestXPC",@"WallpaperExtensionChoiceRequestXPC",@"WallpaperChoiceRequestAdditionResultXPC",
      @"WallpaperMigrationVersionXPC",@"AuditTokenXPC"];
    for (NSString *n in names) {
      Class c = NSClassFromString(n);
      printf("=== %s  instanceSize=%zu\n", n.UTF8String, c ? class_getInstanceSize(c) : 0);
      if (!c) continue;
      id o = nil;
      @try { o = [[c alloc] init]; } @catch (id e) { printf("  init threw: %s\n", [[e description] UTF8String]); continue; }
      @try {
        NSError *err = nil;
        NSData *d = [NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:&err];
        if (!d) { printf("  archive failed: %s\n", [[err description] UTF8String]); continue; }
        id pl = [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL];
        NSData *x = [NSPropertyListSerialization dataWithPropertyList:pl format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        NSString *s = [[NSString alloc] initWithData:x encoding:NSUTF8StringEncoding];
        // show only the $objects section, compactly
        NSDictionary *top = pl; NSArray *objs = top[@"$objects"];
        printf("  archived %lu bytes; $objects = %s\n", (unsigned long)d.length, [[objs description] UTF8String]);
      } @catch (id e) { printf("  archive threw: %s\n", [[e description] UTF8String]); }
    }
  }
  return 0;
}
