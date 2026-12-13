#import <Foundation/Foundation.h>

@interface SXController : NSObject
+ (instancetype)shared;
- (void)activate;      // called from the home-button hold hook
- (void)cancel;
@end
