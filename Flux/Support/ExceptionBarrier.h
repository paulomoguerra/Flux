#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `work` and turns an Objective-C exception into an error Swift can catch.
/// AVAudioEngine raises exceptions when the device changes under it. Swift cannot catch them, and one that
/// escapes from a task leaves the main actor unusable, so the app dies later somewhere unrelated.
@interface ExceptionBarrier : NSObject
+ (BOOL)run:(NS_NOESCAPE void (^)(void))work error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
