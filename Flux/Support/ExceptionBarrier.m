#import "ExceptionBarrier.h"

@implementation ExceptionBarrier

+ (BOOL)run:(NS_NOESCAPE void (^)(void))work error:(NSError **)error {
    @try {
        work();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"Flux" code:2 userInfo:@{
                NSLocalizedDescriptionKey: exception.reason ?: exception.name,
            }];
        }
        return NO;
    }
}

@end
