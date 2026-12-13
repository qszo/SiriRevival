#import "SXOverlay.h"
#import <QuartzCore/QuartzCore.h>

@implementation SXOverlay {
    UIWindow *_window;
    UIView *_orb;
    UILabel *_title;
    UILabel *_body;
}

- (void)build {
    CGRect b = [UIScreen mainScreen].bounds;
    _window = [[UIWindow alloc] initWithFrame:b];
    _window.windowLevel = UIWindowLevelAlert + 100;
    _window.backgroundColor = [UIColor colorWithWhite:0 alpha:0.88];

    _orb = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 120, 120)];
    _orb.center = CGPointMake(b.size.width / 2, b.size.height * 0.30);
    _orb.layer.cornerRadius = 60;
    _orb.layer.borderWidth = 3;
    _orb.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor;
    _orb.backgroundColor = [UIColor colorWithRed:0.1 green:0.45 blue:0.95 alpha:1];
    [_window addSubview:_orb];

    _title = [[UILabel alloc] initWithFrame:CGRectMake(20, b.size.height * 0.30 + 90, b.size.width - 40, 30)];
    _title.backgroundColor = [UIColor clearColor];
    _title.textColor = [UIColor whiteColor];
    _title.textAlignment = NSTextAlignmentCenter;
    _title.font = [UIFont boldSystemFontOfSize:20];
    [_window addSubview:_title];

    _body = [[UILabel alloc] initWithFrame:CGRectMake(24, b.size.height * 0.30 + 130, b.size.width - 48, b.size.height * 0.4)];
    _body.backgroundColor = [UIColor clearColor];
    _body.textColor = [UIColor colorWithWhite:0.92 alpha:1];
    _body.textAlignment = NSTextAlignmentCenter;
    _body.numberOfLines = 0;
    _body.font = [UIFont systemFontOfSize:17];
    _body.lineBreakMode = NSLineBreakByWordWrapping;
    [_window addSubview:_body];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
    [_window addGestureRecognizer:tap];
}

- (void)tapped { if (self.onTap) self.onTap(); }

- (void)showWithState:(SXState)state text:(NSString *)text {
    if (!_window) [self build];
    if (_window.hidden) {      // never makeKeyAndVisible inside SpringBoard
        _window.alpha = 0;
        _window.hidden = NO;
        [UIView animateWithDuration:0.2 animations:^{ _window.alpha = 1; }];
    }
    [self setState:state text:text];
}

- (void)setState:(SXState)state text:(NSString *)text {
    if (!_window) return;
    NSString *title = @"";
    UIColor *color = [UIColor colorWithRed:0.1 green:0.45 blue:0.95 alpha:1];
    switch (state) {
        case SXStateListening: title = @"Listening..."; break;
        case SXStateThinking:  title = @"Thinking...";
            color = [UIColor colorWithRed:0.95 green:0.6 blue:0.1 alpha:1]; break;
        case SXStateSpeaking:  title = @"";
            color = [UIColor colorWithRed:0.2 green:0.75 blue:0.4 alpha:1]; break;
        case SXStateMessage:   title = @"";
            color = [UIColor colorWithWhite:0.4 alpha:1]; break;
    }
    _title.text = title;
    _body.text = text ?: @"";
    _orb.backgroundColor = color;
    [_orb.layer removeAllAnimations];
    _orb.transform = CGAffineTransformIdentity;
    if (state == SXStateThinking) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        a.fromValue = @1.0; a.toValue = @1.12; a.duration = 0.6;
        a.autoreverses = YES; a.repeatCount = HUGE_VALF;
        [_orb.layer addAnimation:a forKey:@"pulse"];
    }
}

- (void)setLevel:(float)level {
    if (!_window || _window.hidden) return;
    CGFloat s = 1.0 + 0.35 * MAX(0, MIN(1, level));
    [UIView animateWithDuration:0.08 animations:^{
        _orb.transform = CGAffineTransformMakeScale(s, s);
    }];
}

- (void)hide {
    if (!_window) return;
    [_orb.layer removeAllAnimations];
    [UIView animateWithDuration:0.2 animations:^{ _window.alpha = 0; }
                     completion:^(BOOL f) { _window.hidden = YES; }];
}
@end
