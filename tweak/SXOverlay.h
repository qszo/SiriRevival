#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SXState) {
    SXStateListening,
    SXStateThinking,
    SXStateSpeaking,
    SXStateMessage
};

@interface SXOverlay : NSObject
@property (nonatomic, copy) void (^onTap)(void);
- (void)showWithState:(SXState)state text:(NSString *)text;
- (void)setState:(SXState)state text:(NSString *)text;
- (void)setLevel:(float)level;   // 0..1 microphone level
- (void)hide;
@end
