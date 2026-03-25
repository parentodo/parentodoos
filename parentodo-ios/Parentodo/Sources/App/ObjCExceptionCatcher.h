#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Catches Objective-C NSExceptions that Swift's do-catch cannot handle.
/// Used to capture startup crash details for Crashlytics.
@interface ObjCExceptionCatcher : NSObject

/// Runs the block inside @try/@catch. Returns nil on success,
/// or an NSError describing the caught NSException.
+ (nullable NSError *)runCatchingBlock:(void(NS_NOESCAPE ^)(void))block;

@end

NS_ASSUME_NONNULL_END
