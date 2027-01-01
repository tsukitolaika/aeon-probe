#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *logPath;

static void logLine(NSString *fmt, ...) {
    va_list args; va_start(args, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [s stringByAppendingString:@"\n"];
    if (!logPath) logPath = @"/var/mobile/Documents/aeon-probe.log";
    if ([[NSFileManager defaultManager] fileExistsAtPath:logPath]) {
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } else {
        [line writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    NSLog(@"[Probe] %@", s);
}

typedef void (^CompletionBlock)(id);

static IMP orig_getDocPath;
static void hooked_getDocPath(id self, SEL _cmd, NSString *path, id completion) {
    logLine(@"[Probe] getDocumentWithPath: %@", path);
    CompletionBlock orig = (CompletionBlock)completion;
    CompletionBlock wrapped = ^(id result) {
        @try {
            if ([result isKindOfClass:[NSError class]]) {
                NSError *e = (NSError *)result;
                logLine(@"[Probe] NSError %@/%ld: %@ | %@", e.domain, (long)e.code, e.localizedDescription, e.userInfo);
            } else {
                SEL ex = NSSelectorFromString(@"exists");
                BOOL exists = [result respondsToSelector:ex] ? ((BOOL(*)(id,SEL))objc_msgSend)(result, ex) : NO;
                SEL ds = NSSelectorFromString(@"data");
                id data = [result respondsToSelector:ds] ? ((id(*)(id,SEL))objc_msgSend)(result, ds) : nil;
                logLine(@"[Probe] snapshot exists=%d data=%@", exists, data);
            }
        } @catch (NSException *ex) { logLine(@"[Probe] exc: %@", ex); }
        if (orig) orig(result);
    };
    ((void(*)(id,SEL,NSString*,id))orig_getDocPath)(self, _cmd, path, wrapped);
}

static IMP orig_getDocRef;
static void hooked_getDocRef(id self, SEL _cmd, id completion) {
    logLine(@"[Probe] getDocumentWithCompletion on %@", self);
    CompletionBlock orig = (CompletionBlock)completion;
    CompletionBlock wrapped = ^(id result) {
        @try {
            if ([result isKindOfClass:[NSError class]]) {
                NSError *e = (NSError *)result;
                logLine(@"[Probe] ref NSError %@/%ld: %@ | %@", e.domain, (long)e.code, e.localizedDescription, e.userInfo);
            } else {
                logLine(@"[Probe] ref result=%@", result);
            }
        } @catch (NSException *ex) { logLine(@"[Probe] exc(ref): %@", ex); }
        if (orig) orig(result);
    };
    ((void(*)(id,SEL,id))orig_getDocRef)(self, _cmd, wrapped);
}

__attribute__((constructor))
static void install(void) {
    logLine(@"[Probe] loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);
    Class c = objc_getClass("FIRFirestore");
    if (!c) { logLine(@"[Probe] FIRFirestore not found"); return; }
    Method m1 = class_getInstanceMethod(c, NSSelectorFromString(@"getDocumentWithPath:completion:"));
    if (m1) { orig_getDocPath = method_setImplementation(m1, (IMP)hooked_getDocPath); logLine(@"[Probe] hooked getDocumentWithPath"); }
    Class rc = objc_getClass("FIRDocumentReference");
    if (rc) {
        Method m2 = class_getInstanceMethod(rc, NSSelectorFromString(@"getDocumentWithCompletion:"));
        if (m2) { orig_getDocRef = method_setImplementation(m2, (IMP)hooked_getDocRef); logLine(@"[Probe] hooked getDocumentWithCompletion"); }
    }
}
