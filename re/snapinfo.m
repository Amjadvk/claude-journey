// Prints IMP addresses + ivar type for WallpaperSnapshotXPC, then waits so lldb can attach.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
int main(int argc, char **argv) { @autoreleasepool {
  dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW);
  for (int i = 1; i < argc; i++) {
    Class c = NSClassFromString(@(argv[i]));
    printf("%s enc=%p dec=%p\n", argv[i], (void*)class_getMethodImplementation(c, @selector(encodeWithCoder:)), (void*)class_getMethodImplementation(c, @selector(initWithCoder:)));
    unsigned n; Ivar *iv = class_copyIvarList(c, &n);
    for (unsigned k = 0; k < n; k++) printf("  ivar %s type='%s' off=%td\n", ivar_getName(iv[k]), ivar_getTypeEncoding(iv[k]), ivar_getOffset(iv[k]));
    Dl_info d; if (dladdr((void*)class_getMethodImplementation(c, @selector(encodeWithCoder:)), &d)) printf("  enc sym=%s\n", d.dli_sname);
    if (dladdr((void*)class_getMethodImplementation(c, @selector(initWithCoder:)), &d)) printf("  dec sym=%s\n", d.dli_sname);
  }
}}
