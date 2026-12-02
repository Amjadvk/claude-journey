// Offline research: which keys does each Apple *XPC class ask its decoder for?
#import <Foundation/Foundation.h>
#import <dlfcn.h>
@interface Spy : NSKeyedUnarchiver @end
@implementation Spy
- (id)decodeObjectForKey:(NSString *)k { printf("    asks decodeObjectForKey:\"%s\"\n", k.UTF8String); return [super decodeObjectForKey:k]; }
- (id)decodeObjectOfClasses:(NSSet *)c forKey:(NSString *)k { printf("    asks decodeObjectOfClasses:forKey:\"%s\"  classes=%s\n", k.UTF8String, [[[c allObjects] description] UTF8String]); return [super decodeObjectOfClasses:c forKey:k]; }
- (id)decodeObjectOfClass:(Class)c forKey:(NSString *)k { printf("    asks decodeObjectOfClass:forKey:\"%s\" (%s)\n", k.UTF8String, NSStringFromClass(c).UTF8String); return [super decodeObjectOfClass:c forKey:k]; }
- (BOOL)containsValueForKey:(NSString *)k { printf("    asks containsValueForKey:\"%s\"\n", k.UTF8String); return [super containsValueForKey:k]; }
- (NSInteger)decodeIntegerForKey:(NSString *)k { printf("    asks decodeIntegerForKey:\"%s\"\n", k.UTF8String); return [super decodeIntegerForKey:k]; }
- (int)decodeIntForKey:(NSString *)k { printf("    asks decodeIntForKey:\"%s\"\n", k.UTF8String); return [super decodeIntForKey:k]; }
- (const uint8_t *)decodeBytesForKey:(NSString *)k returnedLength:(NSUInteger *)l { printf("    asks decodeBytesForKey:\"%s\"\n", k.UTF8String); return [super decodeBytesForKey:k returnedLength:l]; }
@end
@interface FakeRoot : NSObject <NSSecureCoding> @end
@implementation FakeRoot
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:@"x" forKey:@"dummy"]; }
- (instancetype)initWithCoder:(NSCoder *)c { return self; }
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW);
    for (int i = 1; i < argc; i++) {
      NSString *name = @(argv[i]); Class real = NSClassFromString(name);
      printf("=== %s\n", argv[i]); fflush(stdout);
      NSKeyedArchiver *ar = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
      [ar setClassName:name forClass:[FakeRoot class]];
      [ar encodeObject:[FakeRoot new] forKey:NSKeyedArchiveRootObjectKey]; [ar finishEncoding];
      NSError *err = nil;
      Spy *u = [[Spy alloc] initForReadingFromData:ar.encodedData error:&err];
      u.requiresSecureCoding = YES; u.decodingFailurePolicy = NSDecodingFailurePolicySetErrorAndReturn;
      id o = [u decodeObjectOfClass:real forKey:NSKeyedArchiveRootObjectKey];
      printf("    -> %s (error: %s)\n", o ? "decoded" : "nil", u.error ? [[u.error localizedDescription] UTF8String] : "none"); fflush(stdout);
    }
  }
  return 0;
}
