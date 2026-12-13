// FishJudge — 判定开关 App（配合同目录的 PhiraJudge.dylib 使用）
// 写入 NSUserDefaults suite org.flos.phira.judgeswitch 的 mode：
//   0 = 关闭（原版）  1 = Miss → PERFECT   2 = Miss → GOOD
#import <UIKit/UIKit.h>

static NSString *const kDomain = @"org.flos.phira.judgeswitch";

static int current_mode(void) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDomain];
    return (int)[d integerForKey:@"mode"];
}

static void set_mode(int m) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDomain];
    [d setInteger:m forKey:@"mode"];
    [d synchronize];
}

@interface RootVC : UIViewController
@property (nonatomic, strong) UILabel *status;
@end

@implementation RootVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.09 blue:0.13 alpha:1.0];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 70, self.view.bounds.size.width, 44)];
    title.text = @"Phira 判定开关";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:30];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];

    self.status = [[UILabel alloc] initWithFrame:CGRectMake(0, 130, self.view.bounds.size.width, 60)];
    self.status.textColor = [UIColor colorWithRed:0.4 green:0.9 blue:1.0 alpha:1.0];
    self.status.font = [UIFont systemFontOfSize:22];
    self.status.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.status];

    NSArray *titles = @[@"关闭（原版）", @"Miss → PERFECT", @"Miss → GOOD"];
    CGFloat w = 420, h = 64, y = 230;
    for (int i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake((self.view.bounds.size.width - w) / 2, y + i * (h + 24), w, h);
        [b setTitle:titles[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:22];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithRed:0.18 green:0.24 blue:0.34 alpha:1.0];
        b.layer.cornerRadius = 12;
        b.tag = i;
        [b addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(40, y + 3 * (h + 24) + 20,
                                                             self.view.bounds.size.width - 80, 120)];
    hint.numberOfLines = 0;
    hint.text = @"选完直接切回 Phira 即可生效（dylib 每 0.4 秒读一次）。\n改动需要 Phira 正在运行才看得到效果。";
    hint.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
    hint.font = [UIFont systemFontOfSize:16];
    hint.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:hint];

    [self refresh];
}

- (void)refresh {
    int m = current_mode();
    NSArray *names = @[@"当前：关闭（原版判定）", @"当前：Miss → PERFECT", @"当前：Miss → GOOD"];
    self.status.text = names[m];
}

- (void)tap:(UIButton *)sender {
    set_mode((int)sender.tag);
    [self refresh];
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [[RootVC alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
