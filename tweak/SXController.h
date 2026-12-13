#import <Foundation/Foundation.h>

@interface SXController : NSObject
+ (instancetype)shared;
- (BOOL)activate;      // called from the home-button hold hook; YES = we handled the press
- (void)cancel;
@end
