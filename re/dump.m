#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
static void dumpProto(Protocol *p) {
  printf("@protocol %s\n", protocol_getName(p));
  unsigned n=0; Protocol * __unsafe_unretained *ps = protocol_copyProtocolList(p,&n);
  for (unsigned i=0;i<n;i++) printf("  <%s>\n", protocol_getName(ps[i]));
  for (int req=1; req>=0; req--) for (int inst=1; inst>=0; inst--) {
    unsigned m=0; struct objc_method_description *d = protocol_copyMethodDescriptionList(p, req, inst, &m);
    for (unsigned i=0;i<m;i++) printf("  %s%s %s  %s\n", req?"":"@optional ", inst?"-":"+", sel_getName(d[i].name), d[i].types);
    free(d);
  }
}
int main(int argc, char **argv) {
  for (int a=1;a<argc;a++) { void *h = dlopen(argv[a], RTLD_NOW); if(!h) printf("dlopen fail %s: %s\n", argv[a], dlerror()); }
  unsigned pc=0; Protocol * __unsafe_unretained *ps = objc_copyProtocolList(&pc);
  for (unsigned i=0;i<pc;i++) { const char *nm=protocol_getName(ps[i]); if (strstr(nm,"Wallpaper")) dumpProto(ps[i]); }
  unsigned cc=0; Class *cs = objc_copyClassList(&cc);
  for (unsigned i=0;i<cc;i++) {
    const char *nm = class_getName(cs[i]); const char *img = class_getImageName(cs[i]);
    if (!img || !strstr(img,"Wallpaper")) continue;
    printf("@class %s : %s  [%s]\n", nm, class_getSuperclass(cs[i])?class_getName(class_getSuperclass(cs[i])):"-", strrchr(img,'/')+1);
    unsigned k=0; Protocol * __unsafe_unretained *cp = class_copyProtocolList(cs[i],&k); for(unsigned j=0;j<k;j++) printf("  <%s>\n",protocol_getName(cp[j])); free(cp);
    unsigned iv=0; Ivar *ivs = class_copyIvarList(cs[i],&iv); for(unsigned j=0;j<iv;j++) printf("  ivar %s %s @%td\n", ivar_getName(ivs[j]), ivar_getTypeEncoding(ivs[j]), ivar_getOffset(ivs[j])); free(ivs);
    unsigned pr=0; objc_property_t *props = class_copyPropertyList(cs[i],&pr); for(unsigned j=0;j<pr;j++) printf("  prop %s %s\n", property_getName(props[j]), property_getAttributes(props[j])); free(props);
    unsigned mc=0; Method *ms = class_copyMethodList(cs[i],&mc); for(unsigned j=0;j<mc;j++) printf("  - %s %s\n", sel_getName(method_getName(ms[j])), method_getTypeEncoding(ms[j])); free(ms);
    unsigned cm=0; Method *cms = class_copyMethodList(object_getClass(cs[i]),&cm); for(unsigned j=0;j<cm;j++) printf("  + %s\n", sel_getName(method_getName(cms[j]))); free(cms);
  }
  return 0;
}
