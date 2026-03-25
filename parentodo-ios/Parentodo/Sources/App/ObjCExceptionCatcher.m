#import "ObjCExceptionCatcher.h"

@implementation ObjCExceptionCatcher

+ (nullable NSError *)runCatchingBlock:(void(NS_NOESCAPE ^)(void))block {
    @try {
        block();
        return nil;
    } @catch (NSException *exception) {
        NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
        userInfo[@"ExceptionName"] = exception.name;
        userInfo[@"ExceptionReason"] = exception.reason ?: @"unknown";
        if (exception.userInfo) {
            userInfo[@"ExceptionUserInfo"] = [exception.userInfo description];
        }
        if (exception.callStackSymbols) {
            userInfo[@"CallStackSymbols"] = [exception.callStackSymbols componentsJoinedByString:@"\n"];
        }
        return [NSError errorWithDomain:@"ObjCException"
                                   code:1
                               userInfo:userInfo];
    }
}

@end
