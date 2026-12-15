// FishJudge — tiny switch app: writes a plain text mode file that the root
// daemon (fishjudged) polls. Signed with jailbreak entitlements so it may write
// outside its sandbox.
#import <UIKit/UIKit.h>

#define MODE_PATH "/var/mobile/Library/Preferences/fishjudge_mode.txt"

static int readMode(void) {
    NSString *s = [NSString stringWithContentsOfFile:@MODE_PATH
                                            encoding:NSUTF8StringEncoding
                                               error:NULL];
    int m = s ? s.intValue : 0;
    return (m >= 0 && m <= 4) ? m : 0;
}

static void writeMode(int m) {
    NSString *s = [NSString stringWithFormat:@"%d", m];
    [s writeToFile:@MODE_PATH atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

@interface RootController : UIViewController
@property(nonatomic, strong) UILabel *status;
@end

@implementation RootController

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)sel y:(CGFloat)y {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(40, y, self.view.bounds.size.width - 80, 64);
    b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    b.layer.cornerRadius = 12;
    b.layer.masksToBounds = YES;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 90, self.view.bounds.size.width, 44)];
    title.text = @"判定开关";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:30];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];

    self.status = [[UILabel alloc] initWithFrame:CGRectMake(0, 150, self.view.bounds.size.width, 34)];
    self.status.textColor = [UIColor colorWithRed:0.4 green:0.85 blue:0.9 alpha:1];
    self.status.font = [UIFont systemFontOfSize:20];
    self.status.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.status];

    [self.view addSubview:[self buttonWithTitle:@"关闭（原版）" action:@selector(off:) y:230]];
    [self.view addSubview:[self buttonWithTitle:@"Miss → PERFECT" action:@selector(perfect:) y:320]];
    [self.view addSubview:[self buttonWithTitle:@"Miss → GOOD" action:@selector(good:) y:410]];
    [self.view addSubview:[self buttonWithTitle:@"Good → PERFECT" action:@selector(good2perfect:) y:500]];
    [self.view addSubview:[self buttonWithTitle:@"Miss+Good → PERFECT" action:@selector(allperfect:) y:590]];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(30, 700, self.view.bounds.size.width - 60, 80)];
    hint.numberOfLines = 0;
    hint.textColor = [UIColor grayColor];
    hint.font = [UIFont systemFontOfSize:15];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.text = @"选完直接回游戏即可生效（Phigros 每 0.2 秒同步一次，Phira 每 0.5 秒同步一次）。\nGood → PERFECT 仅在 Phigros 生效；需要游戏正在运行。";
    [self.view addSubview:hint];

    [self refresh];
}

- (void)refresh {
    int m = readMode();
    NSString *st = @"当前：关闭（原版判定）";
    if (m == 1) st = @"当前：Miss → PERFECT";
    else if (m == 2) st = @"当前：Miss → GOOD";
    else if (m == 3) st = @"当前：Good → PERFECT";
    else if (m == 4) st = @"当前：Miss+Good → PERFECT";
    self.status.text = st;
}

- (void)off:(id)s { writeMode(0); [self refresh]; }
- (void)perfect:(id)s { writeMode(1); [self refresh]; }
- (void)good:(id)s { writeMode(2); [self refresh]; }
- (void)good2perfect:(id)s { writeMode(3); [self refresh]; }
- (void)allperfect:(id)s { writeMode(4); [self refresh]; }

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [[RootController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
