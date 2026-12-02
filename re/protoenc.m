#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
extern const char *_protocol_getMethodTypeEncoding(Protocol *, SEL, BOOL isRequired, BOOL isInstance);
int main(int argc, char **argv) { @autoreleasepool {
  dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW);
  unsigned pc; Protocol * __unsafe_unretained *ps = objc_copyProtocolList(&pc);
  for (unsigned i = 0; i < pc; i++) {
    const char *pn = protocol_getName(ps[i]);
    if (!strstr(pn, "Wallpaper") || !strstr(pn, "XPC")) continue;
    printf("@protocol %s\n", pn);
    for (int req = 1; req >= 0; req--) {
      unsigned mc; struct objc_method_description *ms = protocol_copyMethodDescriptionList(ps[i], req, YES, &mc);
      for (unsigned k = 0; k < mc; k++) {
        const char *ext = _protocol_getMethodTypeEncoding(ps[i], ms[k].name, req, YES);
        printf("  %s  %s\n", sel_getName(ms[k].name), ext ? ext : ms[k].types);
      }
      free(ms);
    }
  }
}}
