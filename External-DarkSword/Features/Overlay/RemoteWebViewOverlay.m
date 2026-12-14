//
//  RemoteWebViewOverlay.m
//  External-DarkSword
//
//  Created by Le Tien Dat on 8/25/26.
//

#import "RemoteWebViewOverlay.h"
#import "../../App/Configuration/Config.h"
#import "../../App/Configuration/Macros.h"
#import "OverlayWebSocketServer.h"
#include <dlfcn.h>
extern void ds_log_msg(const char *message);

extern uint64_t remote_getClass(RemoteCall *process, const char *name);
extern uint64_t remote_sel(RemoteCall *process, const char *name);
extern uint64_t remote_msg(RemoteCall *process, uint64_t receiver,
                           uint64_t selector, uint64_t a0, uint64_t a1,
                           uint64_t a2, uint64_t a3);
extern uint64_t remote_NSString(RemoteCall *process, const char *str);
extern uint64_t remote_msg_on_main_thread(RemoteCall *proc, uint64_t target,
                                          uint64_t selector,
                                          const void *const *argData,
                                          const size_t *argSizes,
                                          size_t argCount);
extern CGRect remote_getCGRect(RemoteCall *proc, uint64_t obj, uint64_t sel);

static const CGFloat kOverlayFABSize = 45.0;
static const CGFloat kOverlayFABTrailingInset = 80.0;
static const NSUInteger kMaxNativeESPSlots = 5;

static CGFloat OverlayClamp(CGFloat value, CGFloat lower, CGFloat upper) {
    return MIN(MAX(value, lower), upper);
}

#pragma mark - RemoteWebViewOverlay

@interface RemoteWebViewOverlay ()

@property(nonatomic, assign, readwrite) RemoteCall *remoteCall;
@property(nonatomic, assign, readwrite) BOOL springBoardMode;
@property(nonatomic, assign, readwrite) RemoteObjectRef window;
@property(nonatomic, assign, readwrite) RemoteObjectRef fabWindow;
@property(nonatomic, assign, readwrite) RemoteObjectRef menuWindow;
@property(nonatomic, assign, readwrite) RemoteObjectRef targetScene;
@property(nonatomic, assign, readwrite) BOOL needsLandscapeRotation;
@property(nonatomic, assign, readwrite) CGFloat portraitWidth;
@property(nonatomic, assign, readwrite) CGFloat portraitHeight;
@property(nonatomic, assign, readwrite) RemoteObjectRef parentView;
@property(nonatomic, assign) RemoteObjectRef espShieldField;
@property(nonatomic, assign) RemoteObjectRef menuShieldField;
@property(nonatomic, assign) RemoteObjectRef fabShieldField;
@property(nonatomic, assign, readwrite) RemoteObjectRef webView;
@property(nonatomic, assign) RemoteObjectRef menuWebView;
@property(nonatomic, assign) RemoteObjectRef floatButtonWebView;
@property(nonatomic, assign, readwrite) BOOL isOverlayReady;
@property(nonatomic, assign, readwrite) CGFloat cachedScreenWidth;
@property(nonatomic, assign, readwrite) CGFloat cachedScreenHeight;
@property(nonatomic, assign) BOOL menuVisible;
@property(nonatomic, assign) BOOL hasCustomFloatButtonPosition;
@property(nonatomic, assign) CGFloat floatButtonXRatio;
@property(nonatomic, assign) CGFloat floatButtonYRatio;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *nativeBoxViews;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *nativeHpBgViews;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *nativeHpFillViews;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *nativeLabels;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *nativeSlotMasks;
@property(nonatomic, strong) NSMutableArray<NSString *> *nativeLastTexts;
@property(nonatomic, strong) NSMutableArray<NSValue *> *nativeLastBoxFrames;
@property(nonatomic, strong) NSMutableArray<NSValue *> *nativeLastHpBgFrames;
@property(nonatomic, strong) NSMutableArray<NSValue *> *nativeLastHpFillFrames;
@property(nonatomic, strong) NSMutableArray<NSValue *> *nativeLastLabelFrames;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *cachedClasses;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *cachedSelectors;
@property(nonatomic, assign) RemoteObjectRef clsNSInvocation;
@property(nonatomic, assign) uint64_t selInvocationWithMethodSignature;
@property(nonatomic, assign) uint64_t selSetSelector;
@property(nonatomic, assign) uint64_t selSetArgumentAtIndex;
@property(nonatomic, assign) uint64_t selPerformOnMainThread;
@property(nonatomic, assign) uint64_t selInvokeWithTarget;
@property(nonatomic, assign) RemoteObjectRef sigSetFrame;
@property(nonatomic, assign) RemoteObjectRef sigSetHidden;
@property(nonatomic, assign) RemoteObjectRef sigSetText;
@property(nonatomic, assign) void *fnAutoreleasePoolPush;
@property(nonatomic, assign) void *fnAutoreleasePoolPop;
@property(nonatomic, assign) CFAbsoluteTime nextNativeUpdateTime;
@property(nonatomic, assign) BOOL hadVisibleNativeSlot;
@property(nonatomic, assign) RemoteObjectRef statusBannerLabel;
@property(nonatomic, assign) CFAbsoluteTime bannerHideTimestamp;
@property(nonatomic, assign) BOOL bannerHidden;
@property(nonatomic, assign) NSInteger appliedContainerOri;
@property(nonatomic, assign) CFAbsoluteTime nextOrientationCheckTime;

@end

@implementation RemoteWebViewOverlay

#pragma mark - Init

- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall {
    return [self initWithRemoteCall:remoteCall springBoardMode:NO];
}

- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall
                   springBoardMode:(BOOL)springBoardMode {
    self = [super init];
    if (self) {
        _remoteCall = remoteCall;
        _springBoardMode = springBoardMode;
        _window = 0;
        _fabWindow = 0;
        _menuWindow = 0;
        _targetScene = 0;
        _needsLandscapeRotation = NO;
        _portraitWidth = 0;
        _portraitHeight = 0;
        _parentView = 0;
        _espShieldField = 0;
        _menuShieldField = 0;
        _fabShieldField = 0;
        _webView = 0;
        _menuWebView = 0;
        _floatButtonWebView = 0;
        _isOverlayReady = NO;
        _cachedScreenWidth = 0;
        _cachedScreenHeight = 0;
        _menuVisible = NO;
        _hasCustomFloatButtonPosition = NO;
        _floatButtonXRatio = 0;
        _floatButtonYRatio = 0;
        _nativeBoxViews = [NSMutableArray array];
        _nativeHpBgViews = [NSMutableArray array];
        _nativeHpFillViews = [NSMutableArray array];
        _nativeLabels = [NSMutableArray array];
        _nativeSlotMasks = [NSMutableArray array];
        _nativeLastTexts = [NSMutableArray array];
        _nativeLastBoxFrames = [NSMutableArray array];
        _nativeLastHpBgFrames = [NSMutableArray array];
        _nativeLastHpFillFrames = [NSMutableArray array];
        _nativeLastLabelFrames = [NSMutableArray array];
        _cachedClasses = [NSMutableDictionary dictionary];
        _cachedSelectors = [NSMutableDictionary dictionary];
        _fnAutoreleasePoolPush = dlsym(RTLD_DEFAULT, "objc_autoreleasePoolPush");
        _fnAutoreleasePoolPop = dlsym(RTLD_DEFAULT, "objc_autoreleasePoolPop");
        _nextNativeUpdateTime = 0;
        _hadVisibleNativeSlot = NO;
        _statusBannerLabel = 0;
        _bannerHideTimestamp = 0;
        _bannerHidden = YES;
        _appliedContainerOri = 0;
        _nextOrientationCheckTime = 0;
        _manualFlip180 = NO;
    }
    return self;
}

#pragma mark - Remote runtime helpers

- (RemoteObjectRef)getClass:(const char *)name {
    if (!name)
        return 0;
    NSString *key = @(name);
    NSNumber *cached = self.cachedClasses[key];
    if (cached)
        return cached.unsignedLongLongValue;
    RemoteObjectRef cls = remote_getClass(self.remoteCall, name);
    if (cls)
        self.cachedClasses[key] = @(cls);
    return cls;
}

- (uint64_t)getSelector:(const char *)name {
    if (!name)
        return 0;
    NSString *key = @(name);
    NSNumber *cached = self.cachedSelectors[key];
    if (cached)
        return cached.unsignedLongLongValue;
    uint64_t sel = remote_sel(self.remoteCall, name);
    if (sel)
        self.cachedSelectors[key] = @(sel);
    return sel;
}

- (uint64_t)pushRemoteAutoreleasePool {
    if (!self.remoteCall || !self.fnAutoreleasePoolPush)
        return 0;
    uint64_t dummy[1] = {0};
    return [self.remoteCall
        doRemoteCallStableWithTimeout:5
                         functionName:(char *)"objc_autoreleasePoolPush"
                      functionPointer:self.fnAutoreleasePoolPush
                                 args:dummy
                             argCount:0];
}

- (void)popRemoteAutoreleasePool:(uint64_t)pool {
    if (!self.remoteCall || !self.fnAutoreleasePoolPop || !pool)
        return;
    uint64_t args[1] = {pool};
    [self.remoteCall
        doRemoteCallStableWithTimeout:5
                         functionName:(char *)"objc_autoreleasePoolPop"
                      functionPointer:self.fnAutoreleasePoolPop
                                 args:args
                             argCount:1];
}

- (void)prepareCachedInvocationHelpersWithSampleView:(RemoteObjectRef)view
                                         sampleLabel:(RemoteObjectRef)label {
    self.clsNSInvocation = [self getClass:"NSInvocation"];
    self.selInvocationWithMethodSignature =
        [self getSelector:"invocationWithMethodSignature:"];
    self.selSetSelector = [self getSelector:"setSelector:"];
    self.selSetArgumentAtIndex = [self getSelector:"setArgument:atIndex:"];
    self.selPerformOnMainThread =
        [self getSelector:"performSelectorOnMainThread:withObject:waitUntilDone:"];
    self.selInvokeWithTarget = [self getSelector:"invokeWithTarget:"];

    uint64_t selSig = [self getSelector:"methodSignatureForSelector:"];
    uint64_t selRetain = [self getSelector:"retain"];
    if (!selSig || !selRetain)
        return;

    if (view && !self.sigSetFrame) {
        uint64_t s = [self getSelector:"setFrame:"];
        RemoteObjectRef sig =
            s ? remote_msg(self.remoteCall, view, selSig, s, 0, 0, 0) : 0;
        if (sig) {
            remote_msg(self.remoteCall, sig, selRetain, 0, 0, 0, 0);
            self.sigSetFrame = sig;
        }
    }
    if (view && !self.sigSetHidden) {
        uint64_t s = [self getSelector:"setHidden:"];
        RemoteObjectRef sig =
            s ? remote_msg(self.remoteCall, view, selSig, s, 0, 0, 0) : 0;
        if (sig) {
            remote_msg(self.remoteCall, sig, selRetain, 0, 0, 0, 0);
            self.sigSetHidden = sig;
        }
    }
    if (label && !self.sigSetText) {
        uint64_t s = [self getSelector:"setText:"];
        RemoteObjectRef sig =
            s ? remote_msg(self.remoteCall, label, selSig, s, 0, 0, 0) : 0;
        if (sig) {
            remote_msg(self.remoteCall, sig, selRetain, 0, 0, 0, 0);
            self.sigSetText = sig;
        }
    }
}

- (BOOL)fastInvokeOnMainTarget:(RemoteObjectRef)target
                      selector:(uint64_t)selector
                     signature:(RemoteObjectRef)signature
                       argData:(const void *)argData
                       argSize:(size_t)argSize {
    if (!self.remoteCall || !target || !selector)
        return NO;

    if (!self.clsNSInvocation || !signature ||
        !self.selInvocationWithMethodSignature || !self.selSetSelector ||
        !self.selSetArgumentAtIndex || !self.selPerformOnMainThread ||
        !self.selInvokeWithTarget) {
        const void *p[] = {argData};
        size_t s[] = {argSize};
        remote_msg_on_main_thread(self.remoteCall, target, selector, p, s, 1);
        return YES;
    }

    uint64_t inv = remote_msg(self.remoteCall, self.clsNSInvocation,
                              self.selInvocationWithMethodSignature, signature,
                              0, 0, 0);
    if (!inv)
        return NO;

    remote_msg(self.remoteCall, inv, self.selSetSelector, selector, 0, 0, 0);
    uint64_t memRemote = self.remoteCall.trojanMem;
    if (!memRemote)
        return NO;

    if (argData && argSize > 0) {
        if (![self.remoteCall remote_write:memRemote
                                      from:argData
                                      size:argSize]) {
            return NO;
        }
        remote_msg(self.remoteCall, inv, self.selSetArgumentAtIndex, memRemote,
                   2, 0, 0);
    }

    remote_msg(self.remoteCall, inv, self.selPerformOnMainThread,
               self.selInvokeWithTarget, target, 1, 0);
    return YES;
}

static BOOL FrameNearlyEqual(CGRect a, CGRect b) {
    return fabs(a.origin.x - b.origin.x) < 1.5 &&
           fabs(a.origin.y - b.origin.y) < 1.5 &&
           fabs(a.size.width - b.size.width) < 1.5 &&
           fabs(a.size.height - b.size.height) < 1.5;
}

- (RemoteObjectRef)call:(RemoteObjectRef)receiver
               selector:(const char *)selector {
    if (!receiver)
        return 0;
    uint64_t sel = [self getSelector:selector];
    if (!sel)
        return 0;
    return remote_msg(self.remoteCall, receiver, sel, 0, 0, 0, 0);
}

- (RemoteObjectRef)call:(RemoteObjectRef)receiver
               selector:(const char *)selector
               argument:(uint64_t)argument {
    if (!receiver)
        return 0;
    uint64_t sel = [self getSelector:selector];
    if (!sel)
        return 0;
    return remote_msg(self.remoteCall, receiver, sel, argument, 0, 0, 0);
}

- (RemoteObjectRef)callOnMain:(RemoteObjectRef)receiver
                       selector:(const char *)selector {
    if (!receiver)
        return 0;
    uint64_t sel = [self getSelector:selector];
    if (!sel)
        return 0;
    return remote_msg_on_main_thread(self.remoteCall, receiver, sel, NULL,
                                     NULL, 0);
}

- (CGFloat)resolvedLandscapeAngleForOrientation:(NSInteger)ori {
    CGFloat baseAngle = (ori == 4) ? -M_PI_2 : M_PI_2;
    return self.manualFlip180 ? (baseAngle + M_PI) : baseAngle;
}

- (void)applyLandscapeTransformForOrientation:(NSInteger)ori {
    if (!self.springBoardMode || !self.needsLandscapeRotation || !self.parentView)
        return;
    uint64_t setTransformSEL = [self getSelector:"setTransform:"];
    if (!setTransformSEL)
        return;
    CGFloat angle = [self resolvedLandscapeAngleForOrientation:ori];
    CGAffineTransform t = CGAffineTransformMakeRotation(angle);
    const void *p[] = {&t};
    size_t s[] = {sizeof(t)};
    remote_msg_on_main_thread(self.remoteCall, self.parentView, setTransformSEL,
                              p, s, 1);
    self.appliedContainerOri = ori;
}

- (void)updateManualFlip180:(BOOL)flip180 {
    if (self.manualFlip180 == flip180)
        return;
    self.manualFlip180 = flip180;
    if (self.isOverlayReady && self.springBoardMode &&
        self.needsLandscapeRotation && self.parentView) {
        [self applyLandscapeTransformForOrientation:self.appliedContainerOri];
    }
}

- (RemoteObjectRef)createSpringBoardWindowWithBounds:(CGRect)bounds
                                              center:(CGPoint)center
                                         windowLevel:(CGFloat)windowLevel
                                         interactive:(BOOL)interactive
                                              hidden:(BOOL)hidden
                                     rotateLandscape:(BOOL)rotateLandscape {
    (void)bounds;
    (void)center;
    (void)rotateLandscape;

    RemoteObjectRef uiWindowClass = [self getClass:"UIWindow"];
    if (!uiWindowClass)
        return 0;

    ds_log_msg("[SB] 2a: new UIWindow");
    RemoteObjectRef win = [self callOnMain:uiWindowClass selector:"new"];
    if (!win)
        return 0;

    if (self.targetScene) {
        ds_log_msg("[SB] 2b: setWindowScene");
        uint64_t setSceneSEL = [self getSelector:"setWindowScene:"];
        if (setSceneSEL) {
            RemoteObjectRef scene = self.targetScene;
            const void *p[] = {&scene};
            size_t s[] = {sizeof(scene)};
            remote_msg_on_main_thread(self.remoteCall, win, setSceneSEL, p, s, 1);
        }
    }

    uint64_t boundsSEL = [self getSelector:"bounds"];
    CGRect initFrame = CGRectMake(
        0, 0, self.portraitWidth > 0 ? self.portraitWidth : kWidth,
        self.portraitHeight > 0 ? self.portraitHeight : kHeight);
    if (boundsSEL) {
        CGRect sceneWinBounds = remote_getCGRect(self.remoteCall, win, boundsSEL);
        if (sceneWinBounds.size.width > 0 && sceneWinBounds.size.height > 0) {
            initFrame = CGRectMake(0, 0, sceneWinBounds.size.width,
                                   sceneWinBounds.size.height);
        }
    }
    [self setFrame:initFrame forView:win];
    [self setView:win boolValue:NO selector:"setClipsToBounds:"];

    ds_log_msg("[SB] 2c: setRootViewController");
    RemoteObjectRef vcView = 0;
    RemoteObjectRef vcClass = [self getClass:"UIViewController"];
    if (vcClass) {
        RemoteObjectRef vc = [self callOnMain:vcClass selector:"new"];
        if (vc) {
            uint64_t setVcSEL = [self getSelector:"setRootViewController:"];
            if (setVcSEL) {
                const void *p[] = {&vc};
                size_t s[] = {sizeof(vc)};
                remote_msg_on_main_thread(self.remoteCall, win, setVcSEL, p, s,
                                          1);
            }
            vcView = [self callOnMain:vc selector:"view"];
            if (vcView) {
                [self makeWebViewTransparent:vcView];
                [self setView:vcView
                    boolValue:NO
                     selector:"setUserInteractionEnabled:"];
                [self setView:vcView boolValue:NO selector:"setClipsToBounds:"];
            }
        }
    }

    uint64_t setLevelSEL = [self getSelector:"setWindowLevel:"];
    if (setLevelSEL) {
        const void *p[] = {&windowLevel};
        size_t s[] = {sizeof(windowLevel)};
        remote_msg_on_main_thread(self.remoteCall, win, setLevelSEL, p, s, 1);
    }

    [self makeWebViewTransparent:win];
    [self setView:win boolValue:NO selector:"setOpaque:"];
    [self setView:win
        boolValue:interactive
         selector:"setUserInteractionEnabled:"];
    [self setView:win boolValue:hidden selector:"setHidden:"];
    [self callOnMain:win selector:"layoutIfNeeded"];

    RemoteObjectRef hostView = vcView ?: win;
    CGRect hostBounds = initFrame;
    if (boundsSEL && hostView) {
        CGRect measured =
            remote_getCGRect(self.remoteCall, hostView, boundsSEL);
        if (measured.size.width > 0 && measured.size.height > 0) {
            hostBounds = measured;
        }
    }

    NSInteger activeOri = 0;
    RemoteObjectRef uiApplicationClass = [self getClass:"UIApplication"];
    RemoteObjectRef app =
        uiApplicationClass
            ? [self call:uiApplicationClass selector:"sharedApplication"]
            : 0;
    if (app) {
        activeOri =
            (NSInteger)[self callOnMain:app selector:"activeInterfaceOrientation"];
        if (activeOri == 0) {
            activeOri =
                (NSInteger)[self callOnMain:app selector:"statusBarOrientation"];
        }
    }

    CGFloat longSide = MAX(hostBounds.size.width, hostBounds.size.height);
    CGFloat shortSide = MIN(hostBounds.size.width, hostBounds.size.height);
    if (longSide <= 0 || shortSide <= 0) {
        longSide = MAX(kWidth, kHeight);
        shortSide = MIN(kWidth, kHeight);
    }
    self.cachedScreenWidth = longSide;
    self.cachedScreenHeight = shortSide;

    if (hostBounds.size.width < hostBounds.size.height) {
        self.needsLandscapeRotation = YES;
        self.portraitWidth = hostBounds.size.width;
        self.portraitHeight = hostBounds.size.height;
        CGRect landBounds = CGRectMake(0, 0, longSide, shortSide);
        CGPoint hostCenter = CGPointMake(hostBounds.size.width * 0.5,
                                         hostBounds.size.height * 0.5);
        CGFloat angle = [self resolvedLandscapeAngleForOrientation:activeOri];
        self.appliedContainerOri = activeOri;
        RemoteObjectRef container = [self createRemoteUIViewWithFrame:CGRectZero];
        if (container) {
            [self makeWebViewTransparent:container];
            [self setView:container boolValue:NO selector:"setHidden:"];
            [self setView:container boolValue:NO selector:"setClipsToBounds:"];
            uint64_t setBoundsSEL = [self getSelector:"setBounds:"];
            if (setBoundsSEL) {
                const void *p[] = {&landBounds};
                size_t s[] = {sizeof(landBounds)};
                remote_msg_on_main_thread(self.remoteCall, container,
                                          setBoundsSEL, p, s, 1);
            }
            uint64_t setCenterSEL = [self getSelector:"setCenter:"];
            if (setCenterSEL) {
                const void *p[] = {&hostCenter};
                size_t s[] = {sizeof(hostCenter)};
                remote_msg_on_main_thread(self.remoteCall, container,
                                          setCenterSEL, p, s, 1);
            }
            uint64_t setTransformSEL = [self getSelector:"setTransform:"];
            if (setTransformSEL) {
                CGAffineTransform t = CGAffineTransformMakeRotation(angle);
                const void *p[] = {&t};
                size_t s[] = {sizeof(t)};
                remote_msg_on_main_thread(self.remoteCall, container,
                                          setTransformSEL, p, s, 1);
            }
            uint64_t addSubSEL = [self getSelector:"addSubview:"];
            if (addSubSEL) {
                const void *p[] = {&container};
                size_t s[] = {sizeof(container)};
                remote_msg_on_main_thread(self.remoteCall, hostView, addSubSEL,
                                          p, s, 1);
            }
            self.parentView = container;
        } else {
            self.parentView = hostView;
        }
    } else {
        self.needsLandscapeRotation = NO;
        self.parentView = hostView;
    }

    RemoteObjectRef hiddenNow = [self callOnMain:win selector:"isHidden"];
    RemoteObjectRef curScene = [self callOnMain:win selector:"windowScene"];
    {
        char msg[192];
        snprintf(msg, sizeof(msg),
                 "[SB] 2d: win=0x%llx hidden=%llu scene=0x%llx vcView=0x%llx "
                 "host=%.0fx%.0f rot=%d ori=%ld",
                 (unsigned long long)win, (unsigned long long)hiddenNow,
                 (unsigned long long)curScene, (unsigned long long)vcView,
                 hostBounds.size.width, hostBounds.size.height,
                 self.needsLandscapeRotation ? 1 : 0, (long)activeOri);
        ds_log_msg(msg);
    }
    return win;
}

- (void)positionSpringBoardFabWindowForLandscapeFrame:(CGRect)lf {
    if (!self.fabWindow)
        return;

    CGRect bounds = CGRectMake(0, 0, lf.size.width, lf.size.height);
    CGPoint center = self.needsLandscapeRotation
                         ? CGPointMake(self.portraitWidth -
                                           (lf.origin.y + lf.size.height * 0.5),
                                       lf.origin.x + lf.size.width * 0.5)
                         : CGPointMake(lf.origin.x + lf.size.width * 0.5,
                                       lf.origin.y + lf.size.height * 0.5);

    uint64_t setBoundsSEL = [self getSelector:"setBounds:"];
    if (setBoundsSEL) {
        const void *p[] = {&bounds};
        size_t s[] = {sizeof(bounds)};
        remote_msg_on_main_thread(self.remoteCall, self.fabWindow,
                                  setBoundsSEL, p, s, 1);
    }

    uint64_t setCenterSEL = [self getSelector:"setCenter:"];
    if (setCenterSEL) {
        const void *p[] = {&center};
        size_t s[] = {sizeof(center)};
        remote_msg_on_main_thread(self.remoteCall, self.fabWindow,
                                  setCenterSEL, p, s, 1);
    }
}

#pragma mark - Find UIWindow

- (BOOL)findTargetWindow {
    LOG(@"[RemoteWebViewOverlay] Finding target UIWindow (springBoard=%d)...",
        self.springBoardMode ? 1 : 0);
    if (self.springBoardMode) {
        ds_log_msg("[SB] 1a: UIApplication.connectedScenes");
    }

    RemoteObjectRef uiApplicationClass = [self getClass:"UIApplication"];
    if (!uiApplicationClass) {
        LOG(@"[RemoteWebViewOverlay] UIApplication class not found");
        return NO;
    }

    RemoteObjectRef application = [self call:uiApplicationClass
                                    selector:"sharedApplication"];
    if (!application) {
        ds_log_msg("[SB] 1a fail: application=0");
        return NO;
    }

    if (self.springBoardMode) {
        RemoteObjectRef uiWindowClass = [self getClass:"UIWindow"];
        RemoteObjectRef sbWin =
            [self callOnMain:application selector:"statusBarWindow"];
        RemoteObjectRef keyWin =
            [self callOnMain:application selector:"keyWindow"];
        if (!keyWin && uiWindowClass) {
            keyWin =
                [self callOnMain:uiWindowClass selector:"_applicationKeyWindow"];
        }
        RemoteObjectRef sbScene =
            sbWin ? [self callOnMain:sbWin selector:"windowScene"] : 0;
        RemoteObjectRef keyScene =
            keyWin ? [self callOnMain:keyWin selector:"windowScene"] : 0;
        self.targetScene = keyScene ?: sbScene;

        CGRect screenBounds = CGRectMake(0, 0, kWidth, kHeight);
        RemoteObjectRef uiScreenClass = [self getClass:"UIScreen"];
        RemoteObjectRef screen =
            uiScreenClass ? [self call:uiScreenClass selector:"mainScreen"] : 0;
        uint64_t boundsSEL = [self getSelector:"bounds"];
        if (screen && boundsSEL) {
            screenBounds = remote_getCGRect(self.remoteCall, screen, boundsSEL);
        }
        if (screenBounds.size.width <= 0 || screenBounds.size.height <= 0) {
            screenBounds = CGRectMake(0, 0, kWidth, kHeight);
        }

        {
            char msg[192];
            snprintf(msg, sizeof(msg),
                     "[SB] 1b: sbWin=0x%llx(0x%llx) keyWin=0x%llx(0x%llx) scr=%.0fx%.0f",
                     (unsigned long long)sbWin, (unsigned long long)sbScene,
                     (unsigned long long)keyWin, (unsigned long long)keyScene,
                     screenBounds.size.width, screenBounds.size.height);
            ds_log_msg(msg);
        }

        self.portraitWidth = screenBounds.size.width;
        self.portraitHeight = screenBounds.size.height;
        self.needsLandscapeRotation =
            (screenBounds.size.width < screenBounds.size.height);
        self.cachedScreenWidth =
            MAX(screenBounds.size.width, screenBounds.size.height);
        self.cachedScreenHeight =
            MIN(screenBounds.size.width, screenBounds.size.height);

        CGRect fullBounds =
            CGRectMake(0, 0, self.cachedScreenWidth, self.cachedScreenHeight);
        CGPoint fullCenter =
            CGPointMake(self.portraitWidth * 0.5, self.portraitHeight * 0.5);
        self.window =
            [self createSpringBoardWindowWithBounds:fullBounds
                                             center:fullCenter
                                        windowLevel:100000.0
                                        interactive:NO
                                             hidden:NO
                                    rotateLandscape:self.needsLandscapeRotation];
        if (self.window) {
            char msg[128];
            snprintf(msg, sizeof(msg), "[SB] 2e: window=0x%llx parent=0x%llx",
                     (unsigned long long)self.window,
                     (unsigned long long)self.parentView);
            ds_log_msg(msg);
            return YES;
        }
        ds_log_msg("[SB] 2e fail: window=0");
        return NO;
    }

    RemoteObjectRef connectedScenes = [self callOnMain:application
                                              selector:"connectedScenes"];
    if (!connectedScenes) {
        ds_log_msg("[SB] 1a fail: connectedScenes=0");
        return NO;
    }

    RemoteObjectRef scenes = [self callOnMain:connectedScenes
                                     selector:"allObjects"];
    if (!scenes) {
        ds_log_msg("[SB] 1a fail: scenes=0");
        return NO;
    }

    NSUInteger sceneCount = (NSUInteger)[self callOnMain:scenes selector:"count"];
    LOG(@"[RemoteWebViewOverlay] sceneCount = %lu", (unsigned long)sceneCount);
    if (self.springBoardMode) {
        char msg[128];
        snprintf(msg, sizeof(msg),
                 "[SB] 1b: app=0x%llx conn=0x%llx cnt=%lu",
                 application, connectedScenes, (unsigned long)sceneCount);
        ds_log_msg(msg);
        if (sceneCount == 0 || sceneCount > 32) {
            return NO;
        }
    }

    uint64_t objectAtIndexSEL = [self getSelector:"objectAtIndex:"];
    if (!objectAtIndexSEL)
        return NO;

    for (NSUInteger i = 0; i < sceneCount; i++) {
        const void *idxP[] = {&i};
        size_t idxS[] = {sizeof(i)};
        RemoteObjectRef scene = remote_msg_on_main_thread(
            self.remoteCall, scenes, objectAtIndexSEL, idxP, idxS, 1);
        if (!scene)
            continue;

        if (self.springBoardMode) {
            RemoteObjectRef windows = [self callOnMain:scene
                                              selector:"windows"];
            NSUInteger windowCount =
                windows ? (NSUInteger)[self callOnMain:windows selector:"count"]
                        : 0;
            {
                char msg[96];
                snprintf(msg, sizeof(msg), "[SB] 1c: scene[%lu]=0x%llx winCnt=%lu",
                         (unsigned long)i, scene, (unsigned long)windowCount);
                ds_log_msg(msg);
            }
            if (windowCount == 0 && sceneCount > 1)
                continue;

            self.targetScene = scene;
            CGRect screenBounds = CGRectMake(0, 0, kWidth, kHeight);
            RemoteObjectRef screen = [self callOnMain:scene selector:"screen"];
            uint64_t boundsSEL = [self getSelector:"bounds"];
            if (screen && boundsSEL) {
                remote_msg_on_main_thread(self.remoteCall, screen, boundsSEL,
                                          NULL, NULL, 0);
                screenBounds =
                    remote_getCGRect(self.remoteCall, screen, boundsSEL);
            }
            if (screenBounds.size.width <= 0 || screenBounds.size.height <= 0) {
                screenBounds = CGRectMake(0, 0, kWidth, kHeight);
            }

            self.portraitWidth = screenBounds.size.width;
            self.portraitHeight = screenBounds.size.height;
            self.needsLandscapeRotation =
                (screenBounds.size.width < screenBounds.size.height);
            self.cachedScreenWidth =
                MAX(screenBounds.size.width, screenBounds.size.height);
            self.cachedScreenHeight =
                MIN(screenBounds.size.width, screenBounds.size.height);

            CGRect fullBounds = CGRectMake(0, 0, self.cachedScreenWidth,
                                           self.cachedScreenHeight);
            CGPoint fullCenter = CGPointMake(self.portraitWidth * 0.5,
                                             self.portraitHeight * 0.5);
            self.window = [self
                createSpringBoardWindowWithBounds:fullBounds
                                           center:fullCenter
                                      windowLevel:2000.0
                                      interactive:NO
                                           hidden:NO
                                  rotateLandscape:self.needsLandscapeRotation];
            if (self.window) {
                LOG(@"[RemoteWebViewOverlay] Created SpringBoard ESP UIWindow "
                    @"= 0x%llx (%.0fx%.0f rot=%d)",
                    self.window, self.cachedScreenWidth,
                    self.cachedScreenHeight,
                    self.needsLandscapeRotation ? 1 : 0);
                return YES;
            }
            continue;
        }

        RemoteObjectRef windows = [self call:scene selector:"windows"];
        if (!windows)
            continue;

        NSUInteger windowCount =
            (NSUInteger)[self call:windows selector:"count"];
        LOG(@"[RemoteWebViewOverlay] scene[%lu] windowCount = %lu",
            (unsigned long)i, (unsigned long)windowCount);

        for (NSUInteger j = 0; j < windowCount; j++) {
            RemoteObjectRef window = remote_msg(self.remoteCall, windows,
                                                objectAtIndexSEL, j, 0, 0, 0);
            if (!window)
                continue;

            RemoteObjectRef hidden = [self call:window selector:"isHidden"];
            LOG(@"[RemoteWebViewOverlay] window[%lu] = 0x%llx hidden=%llu",
                (unsigned long)j, window, hidden);

            if (hidden)
                continue;

            self.window = window;
            LOG(@"[RemoteWebViewOverlay] FOUND UIWindow = 0x%llx", window);
            return YES;
        }
    }

    LOG(@"[RemoteWebViewOverlay] No visible UIWindow found");
    return NO;
}

#pragma mark - Find parent view

- (BOOL)findParentView {
    if (!self.window) {
        LOG(@"[RemoteWebViewOverlay] window is NULL");
        return NO;
    }

    if (self.springBoardMode && self.parentView) {
        LOG(@"[RemoteWebViewOverlay] parentView = container 0x%llx",
            self.parentView);
        return YES;
    }

    self.parentView = self.window;
    LOG(@"[RemoteWebViewOverlay] parentView = UIWindow 0x%llx", self.window);
    return YES;
}

#pragma mark - Load overlay HTML from bundle

- (NSString *)loadOverlayHTMLResource:(NSString *)resourceName {
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *path = [bundle pathForResource:resourceName ofType:@"html"];
    if (!path) {
        LOG(@"[RemoteWebViewOverlay] %@.html not found in bundle!",
            resourceName);
        return nil;
    }

    NSString *html = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (html.length == 0) {
        LOG(@"[RemoteWebViewOverlay] %@.html is empty!", resourceName);
        return nil;
    }

    LOG(@"[RemoteWebViewOverlay] %@.html loaded from bundle (%lu bytes)",
        resourceName, (unsigned long)html.length);
    uint16_t port = [OverlayWebSocketServer sharedServer].port;
    return [html stringByReplacingOccurrencesOfString:@"%%OVERLAY_WS_PORT%%"
                                           withString:@(port).stringValue];
}

- (void)setView:(RemoteObjectRef)view
      boolValue:(BOOL)value
       selector:(const char *)selectorName {
    if (!view)
        return;

    uint64_t selector = [self getSelector:selectorName];
    if (!selector)
        return;

    const void *params[] = {&value};
    size_t sizes[] = {sizeof(value)};
    remote_msg_on_main_thread(self.remoteCall, view, selector, params, sizes,
                              1);
}

- (void)setFrame:(CGRect)frame forView:(RemoteObjectRef)view {
    if (!view)
        return;

    uint64_t selector = [self getSelector:"setFrame:"];
    if (!selector)
        return;

    const void *params[] = {&frame};
    size_t sizes[] = {sizeof(frame)};
    remote_msg_on_main_thread(self.remoteCall, view, selector, params, sizes,
                              1);
}

- (void)setAutoresizingMask:(NSUInteger)mask forView:(RemoteObjectRef)view {
    if (!view)
        return;

    uint64_t selector = [self getSelector:"setAutoresizingMask:"];
    if (!selector)
        return;

    const void *params[] = {&mask};
    size_t sizes[] = {sizeof(mask)};
    remote_msg_on_main_thread(self.remoteCall, view, selector, params, sizes,
                              1);
}

- (void)setAutoresizingForView:(RemoteObjectRef)view {
    [self setAutoresizingMask:(UIViewAutoresizingFlexibleWidth |
                               UIViewAutoresizingFlexibleHeight)
                      forView:view];
}

- (void)makeWebViewTransparent:(RemoteObjectRef)view {
    RemoteObjectRef uiColorClass = [self getClass:"UIColor"];
    uint64_t clearSelector = [self getSelector:"clearColor"];
    if (uiColorClass && clearSelector) {
        RemoteObjectRef clearColor = remote_msg_on_main_thread(
            self.remoteCall, uiColorClass, clearSelector, NULL, NULL, 0);
        if (clearColor) {
            uint64_t backgroundSelector =
                [self getSelector:"setBackgroundColor:"];
            if (backgroundSelector) {
                const void *params[] = {&clearColor};
                size_t sizes[] = {sizeof(clearColor)};
                remote_msg_on_main_thread(self.remoteCall, view,
                                          backgroundSelector, params, sizes, 1);
            }
        }
    }
    [self setView:view boolValue:NO selector:"setOpaque:"];
}

- (RemoteObjectRef)createCaptureShieldFieldWithFrame:(CGRect)frame
                                         interactive:(BOOL)interactive
                                              hidden:(BOOL)hidden
                                     autoresizesView:(BOOL)autoresizesView
                                         outCanvas:(RemoteObjectRef *)outCanvas {
    if (outCanvas) {
        *outCanvas = self.parentView;
    }
    RemoteObjectRef tfClass = [self getClass:"UITextField"];
    if (!tfClass || !self.parentView) {
        return 0;
    }

    RemoteObjectRef field = [self call:tfClass selector:"alloc"];
    uint64_t initFrameSEL = [self getSelector:"initWithFrame:"];
    if (!field || !initFrameSEL) {
        return 0;
    }

    const void *frameParams[] = {&frame};
    size_t frameSizes[] = {sizeof(frame)};
    field = remote_msg_on_main_thread(self.remoteCall, field, initFrameSEL,
                                      frameParams, frameSizes, 1);
    if (!field) {
        return 0;
    }

    [self setView:field boolValue:YES selector:"setSecureTextEntry:"];
    [self setView:field boolValue:interactive selector:"setEnabled:"];
    [self setView:field boolValue:interactive selector:"setUserInteractionEnabled:"];
    [self setView:field boolValue:hidden selector:"setHidden:"];
    [self makeWebViewTransparent:field];
    if (autoresizesView) {
        [self setAutoresizingForView:field];
    }

    uint64_t addSubviewSEL = [self getSelector:"addSubview:"];
    if (!addSubviewSEL) {
        return 0;
    }
    const void *addFieldParams[] = {&field};
    size_t addFieldSizes[] = {sizeof(field)};
    remote_msg_on_main_thread(self.remoteCall, self.parentView, addSubviewSEL,
                              addFieldParams, addFieldSizes, 1);

    uint64_t layoutSEL = [self getSelector:"layoutIfNeeded"];
    if (layoutSEL) {
        remote_msg_on_main_thread(self.remoteCall, field, layoutSEL, NULL, NULL,
                                  0);
    }

    RemoteObjectRef canvas = 0;
    uint64_t subviewsSEL = [self getSelector:"subviews"];
    RemoteObjectRef subviews =
        subviewsSEL ? remote_msg_on_main_thread(self.remoteCall, field,
                                                subviewsSEL, NULL, NULL, 0)
                    : 0;
    if (subviews) {
        uint64_t firstSEL = [self getSelector:"firstObject"];
        if (firstSEL) {
            canvas = remote_msg_on_main_thread(self.remoteCall, subviews,
                                               firstSEL, NULL, NULL, 0);
        }
    }

    if (canvas) {
        CGRect localBounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
        [self setFrame:localBounds forView:canvas];
        [self setView:canvas boolValue:interactive selector:"setUserInteractionEnabled:"];
        if (autoresizesView) {
            [self setAutoresizingForView:canvas];
        }
        if (outCanvas) {
            *outCanvas = canvas;
        }
        return field;
    }

    return 0;
}

- (RemoteObjectRef)createWebViewWithResource:(NSString *)resourceName
                                       frame:(CGRect)frame
                                 interactive:(BOOL)interactive
                                      hidden:(BOOL)hidden
                             autoresizesView:(BOOL)autoresizesView
                              outShieldField:(RemoteObjectRef *)outShieldField {
    RemoteObjectRef configClass = [self getClass:"WKWebViewConfiguration"];
    RemoteObjectRef webViewClass = [self getClass:"WKWebView"];
    if (!configClass || !webViewClass)
        return 0;

    RemoteObjectRef config = [self call:configClass selector:"alloc"];
    config = config ? [self call:config selector:"init"] : 0;
    if (!config)
        return 0;

    RemoteObjectRef shieldCanvas = self.parentView;
    RemoteObjectRef shieldField =
        [self createCaptureShieldFieldWithFrame:frame
                                    interactive:interactive
                                         hidden:hidden
                                autoresizesView:autoresizesView
                                      outCanvas:&shieldCanvas];
    if (outShieldField) {
        *outShieldField = shieldField;
    }

    CGRect viewFrame = shieldField
                           ? CGRectMake(0, 0, frame.size.width, frame.size.height)
                           : frame;

    RemoteObjectRef view = [self call:webViewClass selector:"alloc"];
    if (!view)
        return 0;

    const void *initParams[] = {&viewFrame, &config};
    size_t initSizes[] = {sizeof(viewFrame), sizeof(config)};
    view = remote_msg_on_main_thread(
        self.remoteCall, view,
        [self getSelector:"initWithFrame:configuration:"], initParams,
        initSizes, 2);
    if (!view)
        return 0;

    [self makeWebViewTransparent:view];
    [self setView:view
        boolValue:interactive
         selector:"setUserInteractionEnabled:"];
    [self setView:view boolValue:NO selector:"setInspectable:"];
    [self setView:view boolValue:(shieldField ? NO : hidden) selector:"setHidden:"];
    if (autoresizesView)
        [self setAutoresizingForView:view];

    NSString *html = [self loadOverlayHTMLResource:resourceName];
    if (!html)
        return 0;

    RemoteObjectRef remoteHTML =
        remote_NSString(self.remoteCall, html.UTF8String);
    uint64_t loadSelector = [self getSelector:"loadHTMLString:baseURL:"];
    if (!remoteHTML || !loadSelector)
        return 0;

    uint64_t nilBaseURL = 0;
    const void *loadParams[] = {&remoteHTML, &nilBaseURL};
    size_t loadSizes[] = {sizeof(remoteHTML), sizeof(nilBaseURL)};
    remote_msg_on_main_thread(self.remoteCall, view, loadSelector, loadParams,
                              loadSizes, 2);

    uint64_t addSubviewSelector = [self getSelector:"addSubview:"];
    if (!addSubviewSelector)
        return 0;
    RemoteObjectRef targetParent = shieldCanvas ?: self.parentView;
    const void *addParams[] = {&view};
    size_t addSizes[] = {sizeof(view)};
    remote_msg_on_main_thread(self.remoteCall, targetParent,
                              addSubviewSelector, addParams, addSizes, 1);
    return view;
}

- (BOOL)refreshWindowBounds {
    if (self.springBoardMode && self.cachedScreenWidth > 0.0 &&
        self.cachedScreenHeight > 0.0) {
        return YES;
    }
    uint64_t selector = [self getSelector:"bounds"];
    if (!selector || !self.window)
        return NO;

    CGRect bounds = remote_getCGRect(self.remoteCall, self.window, selector);
    if (bounds.size.width <= 0.0 || bounds.size.height <= 0.0)
        return NO;

    self.cachedScreenWidth = bounds.size.width;
    self.cachedScreenHeight = bounds.size.height;
    return YES;
}

- (CGRect)floatButtonFrame {
    CGFloat width = MAX(self.cachedScreenWidth, kOverlayFABSize);
    CGFloat height = MAX(self.cachedScreenHeight, kOverlayFABSize);
    CGFloat maxX = MAX(0.0, width - kOverlayFABSize);
    CGFloat maxY = MAX(0.0, height - kOverlayFABSize);
    CGFloat x = MAX(0.0, width - kOverlayFABTrailingInset - kOverlayFABSize);
    CGFloat y = maxY * 0.5;

    if (self.hasCustomFloatButtonPosition) {
        x = self.floatButtonXRatio * maxX;
        y = self.floatButtonYRatio * maxY;
    }

    return CGRectMake(OverlayClamp(x, 0.0, maxX), OverlayClamp(y, 0.0, maxY),
                      kOverlayFABSize, kOverlayFABSize);
}

- (void)broadcastOverlayLayout {
    if (!self.isOverlayReady)
        return;

    CGRect frame = [self floatButtonFrame];
    CGFloat centerX = (frame.origin.x + frame.size.width * 0.5) /
                      MAX(self.cachedScreenWidth, 1.0);
    CGFloat centerY = (frame.origin.y + frame.size.height * 0.5) /
                      MAX(self.cachedScreenHeight, 1.0);
    NSDictionary *layout = @{
        @"screenWidth" : @(self.cachedScreenWidth),
        @"screenHeight" : @(self.cachedScreenHeight),
        @"fabSize" : @(kOverlayFABSize),
        @"fabCenterX" : @(centerX),
        @"fabCenterY" : @(centerY),
        @"menuVisible" : @(self.menuVisible)
    };
    NSDictionary *payload = @{@"type" : @"overlayLayout", @"layout" : layout};
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload
                                                   options:0
                                                     error:nil];
    if (data.length > 0)
        [[OverlayWebSocketServer sharedServer] broadcastTextData:data];
}

#pragma mark - Setup base overlay

- (BOOL)setupBaseOverlay {
    if (self.isOverlayReady && (self.springBoardMode || self.webView)) {
        return YES;
    }

    LOG(@"[RemoteWebViewOverlay] Setting up base overlay...");

    if (![self findTargetWindow]) {
        LOG(@"[RemoteWebViewOverlay] setupBaseOverlay: findTargetWindow "
            @"failed");
        return NO;
    }

    if (![self findParentView]) {
        LOG(@"[RemoteWebViewOverlay] setupBaseOverlay: findParentView failed");
        return NO;
    }

    if (self.springBoardMode) {
        LOG(@"[RemoteWebViewOverlay] SpringBoard native UIView/CALayer bounds: %.0fx%.0f",
            self.cachedScreenWidth, self.cachedScreenHeight);
        return [self setupNativeSpringBoardOverlay];
    }

    if (![[OverlayWebSocketServer sharedServer] start]) {
        LOG(@"[RemoteWebViewOverlay] setupBaseOverlay: WebSocket start failed");
        return NO;
    }

    if (self.springBoardMode && self.cachedScreenWidth > 0 &&
        self.cachedScreenHeight > 0) {
        LOG(@"[RemoteWebViewOverlay] SpringBoard overlay bounds: %.0fx%.0f",
            self.cachedScreenWidth, self.cachedScreenHeight);
    } else {
        uint64_t boundsSEL = [self getSelector:"bounds"];
        if (boundsSEL && self.window) {
            CGRect gameBounds =
                remote_getCGRect(self.remoteCall, self.window, boundsSEL);
            self.cachedScreenWidth = gameBounds.size.width;
            self.cachedScreenHeight = gameBounds.size.height;
            LOG(@"[RemoteWebViewOverlay] Game UIWindow bounds: %.0fx%.0f",
                gameBounds.size.width, gameBounds.size.height);
        } else {
            self.cachedScreenWidth = kWidth;
            self.cachedScreenHeight = kHeight;
            LOG(@"[RemoteWebViewOverlay] Fallback UIScreen: %.0fx%.0f",
                self.cachedScreenWidth, self.cachedScreenHeight);
        }
    }

    RemoteObjectRef wkConfigClass = [self getClass:"WKWebViewConfiguration"];
    if (!wkConfigClass) {
        LOG(@"[RemoteWebViewOverlay] WKWebViewConfiguration class not found");
        return NO;
    }

    RemoteObjectRef config = [self call:wkConfigClass selector:"alloc"];
    if (!config) {
        LOG(@"[RemoteWebViewOverlay] WKWebViewConfiguration alloc failed");
        return NO;
    }

    config = [self call:config selector:"init"];
    if (!config) {
        LOG(@"[RemoteWebViewOverlay] WKWebViewConfiguration init failed");
        return NO;
    }

    LOG(@"[RemoteWebViewOverlay] WKWebViewConfiguration = 0x%llx", config);

    RemoteObjectRef wkWebViewClass = [self getClass:"WKWebView"];
    if (!wkWebViewClass) {
        LOG(@"[RemoteWebViewOverlay] WKWebView class not found");
        return NO;
    }

    RemoteObjectRef webView = [self call:wkWebViewClass selector:"alloc"];
    if (!webView) {
        LOG(@"[RemoteWebViewOverlay] WKWebView alloc failed");
        return NO;
    }

    {
        CGRect frame =
            CGRectMake(0, 0, self.cachedScreenWidth, self.cachedScreenHeight);
        const void *params[] = {&frame, &config};
        size_t sizes[] = {sizeof(frame), sizeof(config)};
        webView = remote_msg_on_main_thread(
            self.remoteCall, webView,
            [self getSelector:"initWithFrame:configuration:"], params, sizes,
            2);
    }

    if (!webView) {
        LOG(@"[RemoteWebViewOverlay] WKWebView initWithFrame:configuration: "
            @"failed");
        return NO;
    }
    LOG(@"[RemoteWebViewOverlay] WKWebView created = 0x%llx", webView);

    {
        RemoteObjectRef uiColorClass = [self getClass:"UIColor"];
        uint64_t clearSEL = [self getSelector:"clearColor"];
        if (uiColorClass && clearSEL) {
            RemoteObjectRef clearColor = remote_msg_on_main_thread(
                self.remoteCall, uiColorClass, clearSEL, NULL, NULL, 0);
            if (clearColor) {
                uint64_t bgSEL = [self getSelector:"setBackgroundColor:"];
                if (bgSEL) {
                    const void *p[] = {&clearColor};
                    size_t s[] = {sizeof(clearColor)};
                    remote_msg_on_main_thread(self.remoteCall, webView, bgSEL,
                                              p, s, 1);
                }
            }
        }
    }

    {
        uint64_t sel = [self getSelector:"setUserInteractionEnabled:"];
        if (sel) {
            BOOL enabled = NO;
            const void *p[] = {&enabled};
            size_t s[] = {sizeof(enabled)};
            remote_msg_on_main_thread(self.remoteCall, webView, sel, p, s, 1);
        }
    }

    {
        uint64_t sel = [self getSelector:"setOpaque:"];
        if (sel) {
            BOOL opaque = NO;
            const void *p[] = {&opaque};
            size_t s[] = {sizeof(opaque)};
            remote_msg_on_main_thread(self.remoteCall, webView, sel, p, s, 1);
        }
    }

    [self setAutoresizingForView:webView];

    {
        uint64_t sel = [self getSelector:"setInspectable:"];
        if (sel) {
            BOOL inspectable = NO;
            const void *p[] = {&inspectable};
            size_t s[] = {sizeof(inspectable)};
            remote_msg_on_main_thread(self.remoteCall, webView, sel, p, s, 1);
        }
    }

    {
        NSString *html = [self loadOverlayHTMLResource:@"overlay_esp"];
        if (!html) {
            LOG(@"[RemoteWebViewOverlay] Failed to load overlay_esp.html");
            return NO;
        }

        uint64_t remoteHTML =
            remote_NSString(self.remoteCall, [html UTF8String]);
        if (!remoteHTML) {
            LOG(@"[RemoteWebViewOverlay] remote_NSString failed for HTML");
            return NO;
        }

        uint64_t loadSEL = [self getSelector:"loadHTMLString:baseURL:"];
        if (loadSEL) {
            uint64_t nilBaseURL = 0;
            const void *p[] = {&remoteHTML, &nilBaseURL};
            size_t s[] = {sizeof(remoteHTML), sizeof(nilBaseURL)};
            remote_msg_on_main_thread(self.remoteCall, webView, loadSEL, p, s,
                                      2);
        }
    }

    CGRect fullScreenFrame =
        CGRectMake(0, 0, self.cachedScreenWidth, self.cachedScreenHeight);
    RemoteObjectRef espCanvas = self.parentView;
    self.espShieldField = [self createCaptureShieldFieldWithFrame:fullScreenFrame
                                                      interactive:NO
                                                           hidden:NO
                                                  autoresizesView:YES
                                                        outCanvas:&espCanvas];
    {
        uint64_t addSubviewSEL = [self getSelector:"addSubview:"];
        if (addSubviewSEL) {
            const void *p[] = {&webView};
            size_t s[] = {sizeof(webView)};
            remote_msg_on_main_thread(self.remoteCall,
                                      espCanvas ?: self.parentView,
                                      addSubviewSEL, p, s, 1);
        }
    }
    RemoteObjectRef savedParent = self.parentView;
    if (self.springBoardMode) {
        CGPoint fullCenter = CGPointMake(self.portraitWidth * 0.5,
                                         self.portraitHeight * 0.5);
        self.menuWindow = [self
            createSpringBoardWindowWithBounds:fullScreenFrame
                                       center:fullCenter
                                  windowLevel:2002.0
                                  interactive:NO
                                       hidden:YES
                              rotateLandscape:self.needsLandscapeRotation];
        if (!self.menuWindow) {
            LOG(@"[RemoteWebViewOverlay] Failed to create SpringBoard menu "
                @"UIWindow");
            return NO;
        }
        self.parentView = self.menuWindow;
    }

    RemoteObjectRef menuShield = 0;
    self.menuWebView = [self createWebViewWithResource:@"overlay_menu"
                                                 frame:fullScreenFrame
                                           interactive:YES
                                                hidden:YES
                                       autoresizesView:YES
                                        outShieldField:&menuShield];
    self.menuShieldField = menuShield;
    self.parentView = savedParent;
    if (!self.menuWebView) {
        LOG(@"[RemoteWebViewOverlay] Failed to create menu WebView");
        return NO;
    }

    CGRect fabLocalFrame = [self floatButtonFrame];
    if (self.springBoardMode) {
        self.fabWindow = [self
            createSpringBoardWindowWithBounds:CGRectMake(0, 0,
                                                         fabLocalFrame.size.width,
                                                         fabLocalFrame.size.height)
                                       center:CGPointZero
                                  windowLevel:2001.0
                                  interactive:YES
                                       hidden:NO
                              rotateLandscape:self.needsLandscapeRotation];
        if (!self.fabWindow) {
            LOG(@"[RemoteWebViewOverlay] Failed to create SpringBoard FAB "
                @"UIWindow");
            return NO;
        }
        [self positionSpringBoardFabWindowForLandscapeFrame:fabLocalFrame];
        self.parentView = self.fabWindow;
        fabLocalFrame = CGRectMake(0, 0, fabLocalFrame.size.width,
                                   fabLocalFrame.size.height);
    }

    RemoteObjectRef fabShield = 0;
    self.floatButtonWebView =
        [self createWebViewWithResource:@"overlay_fab"
                                  frame:fabLocalFrame
                            interactive:YES
                                 hidden:NO
                        autoresizesView:NO
                         outShieldField:&fabShield];
    self.fabShieldField = fabShield;
    self.parentView = savedParent;
    if (!self.floatButtonWebView) {
        LOG(@"[RemoteWebViewOverlay] Failed to create float button WebView");
        return NO;
    }

    self.webView = webView;
    self.isOverlayReady = YES;

    [self broadcastOverlayLayout];

    LOG(@"[RemoteWebViewOverlay] Base overlay ready: esp=0x%llx menu=0x%llx "
        @"fab=0x%llx size=%.0fx%.0f",
        webView, self.menuWebView, self.floatButtonWebView,
        self.cachedScreenWidth, self.cachedScreenHeight);

    return YES;
}

#pragma mark - Overlay interaction and layout

- (void)setOverlayMenuVisible:(BOOL)visible {
    if (!self.isOverlayReady || !self.menuWebView)
        return;

    @synchronized(self) {
        if (self.menuWindow) {
            [self setView:self.menuWindow
                boolValue:!visible
                 selector:"setHidden:"];
            [self setView:self.menuWindow
                boolValue:visible
                 selector:"setUserInteractionEnabled:"];
        }
        if (self.menuShieldField) {
            [self setView:self.menuShieldField
                boolValue:!visible
                 selector:"setHidden:"];
            [self setView:self.menuShieldField
                boolValue:visible
                 selector:"setEnabled:"];
            [self setView:self.menuShieldField
                boolValue:visible
                 selector:"setUserInteractionEnabled:"];
        } else {
            [self setView:self.menuWebView
                boolValue:!visible
                 selector:"setHidden:"];
        }
        self.menuVisible = visible;
        [self broadcastOverlayLayout];
        LOG(@"[RemoteWebViewOverlay] Menu %@", visible ? @"shown" : @"hidden");
    }
}

- (void)toggleOverlayMenu {
    @synchronized(self) {
        [self setOverlayMenuVisible:!self.menuVisible];
    }
}

- (void)setOverlayFloatButtonPositionX:(CGFloat)xRatio y:(CGFloat)yRatio {
    if (!self.isOverlayReady || !self.floatButtonWebView)
        return;

    @synchronized(self) {
        [self refreshWindowBounds];

        CGFloat width = MAX(self.cachedScreenWidth, kOverlayFABSize);
        CGFloat height = MAX(self.cachedScreenHeight, kOverlayFABSize);
        CGFloat maxX = MAX(0.0, width - kOverlayFABSize);
        CGFloat maxY = MAX(0.0, height - kOverlayFABSize);
        CGFloat requestedCenterX = OverlayClamp(xRatio, 0.0, 1.0) * width;
        CGFloat requestedCenterY = OverlayClamp(yRatio, 0.0, 1.0) * height;
        CGFloat x =
            OverlayClamp(requestedCenterX - kOverlayFABSize * 0.5, 0.0, maxX);
        CGFloat y =
            OverlayClamp(requestedCenterY - kOverlayFABSize * 0.5, 0.0, maxY);

        self.hasCustomFloatButtonPosition = YES;
        self.floatButtonXRatio = maxX > 0.0 ? x / maxX : 0.0;
        self.floatButtonYRatio = maxY > 0.0 ? y / maxY : 0.0;
        if (self.fabWindow) {
            [self positionSpringBoardFabWindowForLandscapeFrame:
                      [self floatButtonFrame]];
        } else {
            [self setFrame:[self floatButtonFrame]
                   forView:(self.fabShieldField ?: self.floatButtonWebView)];
        }
        [self broadcastOverlayLayout];
    }
}

- (void)refreshOverlayLayout {
    if (!self.isOverlayReady || !self.floatButtonWebView)
        return;

    @synchronized(self) {
        if (![self refreshWindowBounds])
            return;
        if (self.fabWindow) {
            [self positionSpringBoardFabWindowForLandscapeFrame:
                      [self floatButtonFrame]];
        } else {
            [self setFrame:[self floatButtonFrame]
                   forView:(self.fabShieldField ?: self.floatButtonWebView)];
        }
        [self broadcastOverlayLayout];
    }
}

- (void)teardownOverlay {
    @synchronized(self) {
        if (self.menuWindow) {
            [self setView:self.menuWindow boolValue:YES selector:"setHidden:"];
            [self setView:self.menuWindow
                boolValue:NO
                 selector:"setUserInteractionEnabled:"];
        }
        if (self.fabWindow) {
            [self setView:self.fabWindow boolValue:YES selector:"setHidden:"];
            [self setView:self.fabWindow
                boolValue:NO
                 selector:"setUserInteractionEnabled:"];
        }
        if (self.statusBannerLabel) {
            [self setView:self.statusBannerLabel boolValue:YES selector:"setHidden:"];
            self.statusBannerLabel = 0;
        }
        self.bannerHidden = YES;
        self.bannerHideTimestamp = 0;
        if (self.springBoardMode && self.window) {
            [self setView:self.window boolValue:YES selector:"setHidden:"];
        }
        self.isOverlayReady = NO;
        self.menuVisible = NO;
        self.webView = 0;
        self.menuWebView = 0;
        self.floatButtonWebView = 0;
        self.window = 0;
        self.fabWindow = 0;
        self.menuWindow = 0;
        self.parentView = 0;
        [self.nativeBoxViews removeAllObjects];
        [self.nativeHpBgViews removeAllObjects];
        [self.nativeHpFillViews removeAllObjects];
        [self.nativeLabels removeAllObjects];
        [self.nativeSlotMasks removeAllObjects];
        [self.nativeLastTexts removeAllObjects];
        [self.nativeLastBoxFrames removeAllObjects];
        [self.nativeLastHpBgFrames removeAllObjects];
        [self.nativeLastHpFillFrames removeAllObjects];
        [self.nativeLastLabelFrames removeAllObjects];
        if (self.sigSetFrame) {
            [self callOnMain:self.sigSetFrame selector:"release"];
            self.sigSetFrame = 0;
        }
        if (self.sigSetHidden) {
            [self callOnMain:self.sigSetHidden selector:"release"];
            self.sigSetHidden = 0;
        }
        if (self.sigSetText) {
            [self callOnMain:self.sigSetText selector:"release"];
            self.sigSetText = 0;
        }
        self.hadVisibleNativeSlot = NO;
    }
}

#pragma mark - Native SpringBoard Pure UIView ESP

- (RemoteObjectRef)createRemoteUIViewWithFrame:(CGRect)frame {
    RemoteObjectRef cls = [self getClass:"UIView"];
    if (!cls)
        return 0;
    RemoteObjectRef v = [self callOnMain:cls selector:"new"];
    if (!v)
        return 0;
    if (!CGRectEqualToRect(frame, CGRectZero)) {
        [self setFrame:frame forView:v];
    }
    [self setView:v boolValue:NO selector:"setUserInteractionEnabled:"];
    [self setView:v boolValue:YES selector:"setHidden:"];
    return v;
}

- (RemoteObjectRef)createRemoteUILabelWithFrame:(CGRect)frame {
    RemoteObjectRef cls = [self getClass:"UILabel"];
    if (!cls)
        return 0;
    RemoteObjectRef lbl = [self callOnMain:cls selector:"new"];
    if (!lbl)
        return 0;
    if (!CGRectEqualToRect(frame, CGRectZero)) {
        [self setFrame:frame forView:lbl];
    }
    [self setView:lbl boolValue:NO selector:"setUserInteractionEnabled:"];
    [self setView:lbl boolValue:YES selector:"setHidden:"];
    [self setView:lbl boolValue:YES selector:"setAdjustsFontSizeToFitWidth:"];
    uint64_t minScaleSEL = [self getSelector:"setMinimumScaleFactor:"];
    if (minScaleSEL) {
        CGFloat scale = 0.55;
        const void *p[] = {&scale};
        size_t s[] = {sizeof(scale)};
        remote_msg_on_main_thread(self.remoteCall, lbl, minScaleSEL, p, s, 1);
    }
    return lbl;
}

- (void)tickBannerIfNeeded {
    @synchronized(self) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (!self.bannerHidden && self.statusBannerLabel &&
            now >= self.bannerHideTimestamp) {
            [self setView:self.statusBannerLabel
                boolValue:YES
                 selector:"setHidden:"];
            self.bannerHidden = YES;
        }

        if (self.springBoardMode && self.needsLandscapeRotation &&
            self.parentView && now >= self.nextOrientationCheckTime) {
            self.nextOrientationCheckTime = now + 2.5;
            uint64_t pool = [self pushRemoteAutoreleasePool];
            @try {
                RemoteObjectRef uiApplicationClass =
                    [self getClass:"UIApplication"];
                RemoteObjectRef app =
                    uiApplicationClass
                        ? [self call:uiApplicationClass
                              selector:"sharedApplication"]
                        : 0;
                if (app) {
                    NSInteger curOri = (NSInteger)[self
                        callOnMain:app
                          selector:"activeInterfaceOrientation"];
                    if (curOri == 0) {
                        curOri = (NSInteger)[self callOnMain:app
                                                    selector:"statusBarOrientation"];
                    }
                    if ((curOri == 3 || curOri == 4) &&
                        curOri != self.appliedContainerOri) {
                        [self applyLandscapeTransformForOrientation:curOri];
                        char msg[96];
                        snprintf(msg, sizeof(msg),
                                 "[SB] orientation updated: ori=%ld",
                                 (long)curOri);
                        ds_log_msg(msg);
                    }
                }
            } @finally {
                [self popRemoteAutoreleasePool:pool];
            }
        }
    }
}

- (BOOL)setupNativeSpringBoardOverlay {
    if (!self.window)
        return NO;

    [self.nativeBoxViews removeAllObjects];
    [self.nativeHpBgViews removeAllObjects];
    [self.nativeHpFillViews removeAllObjects];
    [self.nativeLabels removeAllObjects];
    [self.nativeSlotMasks removeAllObjects];
    [self.nativeLastTexts removeAllObjects];
    [self.nativeLastBoxFrames removeAllObjects];
    [self.nativeLastHpBgFrames removeAllObjects];
    [self.nativeLastHpFillFrames removeAllObjects];
    [self.nativeLastLabelFrames removeAllObjects];

    RemoteObjectRef uiColorClass = [self getClass:"UIColor"];
    RemoteObjectRef clearColor =
        uiColorClass ? [self callOnMain:uiColorClass selector:"clearColor"] : 0;
    RemoteObjectRef greenColor =
        uiColorClass ? [self callOnMain:uiColorClass selector:"greenColor"] : 0;
    RemoteObjectRef hpBgColor =
        uiColorClass ? [self callOnMain:uiColorClass selector:"blackColor"] : 0;
    RemoteObjectRef whiteColor =
        uiColorClass ? [self callOnMain:uiColorClass selector:"whiteColor"] : 0;

    uint64_t addSubviewSEL = [self getSelector:"addSubview:"];
    uint64_t setBgSEL = [self getSelector:"setBackgroundColor:"];
    uint64_t setAlphaSEL = [self getSelector:"setAlpha:"];
    uint64_t setTextColorSEL = [self getSelector:"setTextColor:"];
    uint64_t setAlignSEL = [self getSelector:"setTextAlignment:"];
    uint64_t setTextSEL = [self getSelector:"setText:"];
    if (!addSubviewSEL)
        return NO;

    ds_log_msg("[SB] 3a: colors ok");

    RemoteObjectRef espTarget = self.parentView ?: self.window;

    RemoteObjectRef banner =
        [self createRemoteUILabelWithFrame:CGRectMake(60.0, 14.0, 160.0, 20.0)];
    if (banner) {
        if (hpBgColor && setBgSEL) {
            const void *p[] = {&hpBgColor};
            size_t s[] = {sizeof(hpBgColor)};
            remote_msg_on_main_thread(self.remoteCall, banner, setBgSEL, p, s,
                                      1);
        }
        if (setAlphaSEL) {
            CGFloat alpha = 0.72;
            const void *p[] = {&alpha};
            size_t s[] = {sizeof(alpha)};
            remote_msg_on_main_thread(self.remoteCall, banner, setAlphaSEL, p,
                                      s, 1);
        }
        if (greenColor && setTextColorSEL) {
            const void *p[] = {&greenColor};
            size_t s[] = {sizeof(greenColor)};
            remote_msg_on_main_thread(self.remoteCall, banner, setTextColorSEL,
                                      p, s, 1);
        }
        if (setAlignSEL) {
            NSInteger align = NSTextAlignmentCenter;
            const void *p[] = {&align};
            size_t s[] = {sizeof(align)};
            remote_msg_on_main_thread(self.remoteCall, banner, setAlignSEL, p,
                                      s, 1);
        }
        if (setTextSEL) {
            uint64_t rStr =
                remote_NSString(self.remoteCall, "ESP Ready • v1.0.25");
            if (rStr) {
                const void *p[] = {&rStr};
                size_t s[] = {sizeof(rStr)};
                remote_msg_on_main_thread(self.remoteCall, banner, setTextSEL,
                                          p, s, 1);
                [self callOnMain:rStr selector:"release"];
            }
        }
        [self setView:banner boolValue:NO selector:"setHidden:"];
        const void *bp[] = {&banner};
        size_t bs[] = {sizeof(banner)};
        remote_msg_on_main_thread(self.remoteCall, espTarget, addSubviewSEL, bp,
                                  bs, 1);
        self.statusBannerLabel = banner;
        self.bannerHideTimestamp = CFAbsoluteTimeGetCurrent() + 30.0;
        self.bannerHidden = NO;
    }

    RemoteObjectRef cgGreen =
        greenColor ? [self callOnMain:greenColor selector:"CGColor"] : 0;
    uint64_t layerSEL = [self getSelector:"layer"];
    uint64_t setBorderWSEL = [self getSelector:"setBorderWidth:"];
    uint64_t setBorderCSEL = [self getSelector:"setBorderColor:"];
    const CGFloat kBoxInit = 100.0;

    for (NSUInteger i = 0; i < kMaxNativeESPSlots; i++) {
        RemoteObjectRef boxView = [self
            createRemoteUIViewWithFrame:CGRectMake(0.0, 0.0, kBoxInit, kBoxInit)];
        RemoteObjectRef hpBg =
            [self createRemoteUIViewWithFrame:CGRectMake(0.0, 0.0, 40.0, 4.0)];
        RemoteObjectRef hpFill =
            [self createRemoteUIViewWithFrame:CGRectMake(0.0, 0.0, 40.0, 4.0)];
        RemoteObjectRef label =
            [self createRemoteUILabelWithFrame:CGRectMake(0.0, 0.0, 130.0, 14.0)];
        if (!boxView || !hpBg || !hpFill || !label)
            return NO;

        if (clearColor && setBgSEL) {
            const void *p[] = {&clearColor};
            size_t s[] = {sizeof(clearColor)};
            remote_msg_on_main_thread(self.remoteCall, boxView, setBgSEL, p, s,
                                      1);
            remote_msg_on_main_thread(self.remoteCall, label, setBgSEL, p, s,
                                      1);
        }

        RemoteObjectRef boxLayer =
            layerSEL ? remote_msg_on_main_thread(self.remoteCall, boxView,
                                                 layerSEL, NULL, NULL, 0)
                     : 0;
        if (boxLayer) {
            if (setBorderWSEL) {
                CGFloat bw = 1.5;
                const void *p[] = {&bw};
                size_t s[] = {sizeof(bw)};
                remote_msg_on_main_thread(self.remoteCall, boxLayer,
                                          setBorderWSEL, p, s, 1);
            }
            if (cgGreen && setBorderCSEL) {
                const void *p[] = {&cgGreen};
                size_t s[] = {sizeof(cgGreen)};
                remote_msg_on_main_thread(self.remoteCall, boxLayer,
                                          setBorderCSEL, p, s, 1);
            }
        }

        if (hpBgColor && setBgSEL) {
            const void *p[] = {&hpBgColor};
            size_t s[] = {sizeof(hpBgColor)};
            remote_msg_on_main_thread(self.remoteCall, hpBg, setBgSEL, p, s, 1);
            if (setAlphaSEL) {
                CGFloat alpha = 0.65;
                const void *ap[] = {&alpha};
                size_t as[] = {sizeof(alpha)};
                remote_msg_on_main_thread(self.remoteCall, hpBg, setAlphaSEL,
                                          ap, as, 1);
            }
        }
        if (greenColor && setBgSEL) {
            const void *p[] = {&greenColor};
            size_t s[] = {sizeof(greenColor)};
            remote_msg_on_main_thread(self.remoteCall, hpFill, setBgSEL, p, s,
                                      1);
        }
        if (whiteColor && setTextColorSEL) {
            const void *p[] = {&whiteColor};
            size_t s[] = {sizeof(whiteColor)};
            remote_msg_on_main_thread(self.remoteCall, label, setTextColorSEL,
                                      p, s, 1);
        }
        if (setAlignSEL) {
            NSInteger align = NSTextAlignmentCenter;
            const void *p[] = {&align};
            size_t s[] = {sizeof(align)};
            remote_msg_on_main_thread(self.remoteCall, label, setAlignSEL, p, s,
                                      1);
        }

        RemoteObjectRef views[] = {boxView, hpBg, hpFill, label};
        for (int k = 0; k < 4; k++) {
            const void *p[] = {&views[k]};
            size_t s[] = {sizeof(views[k])};
            remote_msg_on_main_thread(self.remoteCall, espTarget,
                                      addSubviewSEL, p, s, 1);
        }

        [self.nativeBoxViews addObject:@(boxView)];
        [self.nativeHpBgViews addObject:@(hpBg)];
        [self.nativeHpFillViews addObject:@(hpFill)];
        [self.nativeLabels addObject:@(label)];
        [self.nativeSlotMasks addObject:@0];
        [self.nativeLastTexts addObject:@""];
        NSValue *zeroRect = [NSValue valueWithCGRect:CGRectZero];
        [self.nativeLastBoxFrames addObject:zeroRect];
        [self.nativeLastHpBgFrames addObject:zeroRect];
        [self.nativeLastHpFillFrames addObject:zeroRect];
        [self.nativeLastLabelFrames addObject:zeroRect];

        if (i == 0) {
            [self prepareCachedInvocationHelpersWithSampleView:boxView
                                                   sampleLabel:label];
            ds_log_msg("[SB] 3b: slot0 ok");
        }
    }

    self.isOverlayReady = YES;
    ds_log_msg("[SB] 3c: native ESP pool ready");
    LOG(@"[RemoteWebViewOverlay] SpringBoard native UIView pool ready (%lu "
        @"slots)",
        (unsigned long)kMaxNativeESPSlots);
    return YES;
}

- (void)hideNativeSlot:(NSUInteger)i {
    if (i >= self.nativeSlotMasks.count)
        return;
    NSUInteger mask = self.nativeSlotMasks[i].unsignedIntegerValue;
    if (mask == 0)
        return;
    uint64_t setHiddenSEL = [self getSelector:"setHidden:"];
    BOOL yesVal = YES;
    if (mask & 1) {
        [self fastInvokeOnMainTarget:self.nativeBoxViews[i].unsignedLongLongValue
                            selector:setHiddenSEL
                           signature:self.sigSetHidden
                             argData:&yesVal
                             argSize:sizeof(yesVal)];
    }
    if (mask & 2) {
        [self fastInvokeOnMainTarget:self.nativeHpBgViews[i].unsignedLongLongValue
                            selector:setHiddenSEL
                           signature:self.sigSetHidden
                             argData:&yesVal
                             argSize:sizeof(yesVal)];
        [self fastInvokeOnMainTarget:self.nativeHpFillViews[i].unsignedLongLongValue
                            selector:setHiddenSEL
                           signature:self.sigSetHidden
                             argData:&yesVal
                             argSize:sizeof(yesVal)];
    }
    if (mask & 4) {
        [self fastInvokeOnMainTarget:self.nativeLabels[i].unsignedLongLongValue
                            selector:setHiddenSEL
                           signature:self.sigSetHidden
                             argData:&yesVal
                             argSize:sizeof(yesVal)];
    }
    self.nativeSlotMasks[i] = @0;
}

- (BOOL)updateNativeSpringBoardTargets:(NSArray<NSDictionary *> *)targets {
    @synchronized(self) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        BOOL forceImmediateClear =
            (targets.count == 0 && self.hadVisibleNativeSlot);
        if (!forceImmediateClear && now < self.nextNativeUpdateTime)
            return YES;
        self.nextNativeUpdateTime = now + 0.06;

        uint64_t pool = [self pushRemoteAutoreleasePool];
    @try {
        [self tickBannerIfNeeded];

        uint64_t setFrameSEL = [self getSelector:"setFrame:"];
        uint64_t setHiddenSEL = [self getSelector:"setHidden:"];
        uint64_t setTextSEL = [self getSelector:"setText:"];
        BOOL noVal = NO;
        BOOL yesVal = YES;
        CGFloat sw =
            self.cachedScreenWidth > 0 ? self.cachedScreenWidth : kWidth;
        CGFloat sh =
            self.cachedScreenHeight > 0 ? self.cachedScreenHeight : kHeight;
        NSUInteger slot = 0;

        for (NSDictionary *data in targets) {
            if (slot >= kMaxNativeESPSlots)
                break;
            if (![data[@"visible"] boolValue])
                continue;

            CGFloat sx = [data[@"sx"] doubleValue];
            CGFloat sy = [data[@"sy"] doubleValue];
            BOOL inBounds = [data[@"onScreen"] boolValue] ||
                            (sx >= -60.0 && sx <= sw + 60.0 && sy >= -60.0 &&
                             sy <= sh + 60.0);
            if (!inBounds)
                continue;

            BOOL drawBox =
                (data[@"drawBox"] != nil) ? [data[@"drawBox"] boolValue] : YES;
            BOOL hasBox = [data[@"hasBox"] boolValue];
            CGFloat bx = [data[@"boxX"] doubleValue];
            CGFloat by = [data[@"boxY"] doubleValue];
            CGFloat bw = [data[@"boxW"] doubleValue];
            CGFloat bh = [data[@"boxH"] doubleValue];
            if (!hasBox || bw <= 2.0 || bh <= 2.0) {
                bw = 36.0;
                bh = 56.0;
                bx = sx - bw * 0.5;
                by = sy - bh * 0.5;
            }
            bw = OverlayClamp(bw, 12.0, 220.0);
            bh = OverlayClamp(bh, 18.0, 320.0);

            RemoteObjectRef boxView =
                self.nativeBoxViews[slot].unsignedLongLongValue;
            RemoteObjectRef hpBg =
                self.nativeHpBgViews[slot].unsignedLongLongValue;
            RemoteObjectRef hpFill =
                self.nativeHpFillViews[slot].unsignedLongLongValue;
            RemoteObjectRef label =
                self.nativeLabels[slot].unsignedLongLongValue;

            NSUInteger prevMask = self.nativeSlotMasks[slot].unsignedIntegerValue;
            NSUInteger newMask = 0;

            if (drawBox) {
                CGRect boxRect = CGRectMake(bx, by, bw, bh);
                if (!(prevMask & 1) ||
                    !FrameNearlyEqual(
                        boxRect,
                        self.nativeLastBoxFrames[slot].CGRectValue)) {
                    [self fastInvokeOnMainTarget:boxView
                                        selector:setFrameSEL
                                       signature:self.sigSetFrame
                                         argData:&boxRect
                                         argSize:sizeof(boxRect)];
                    self.nativeLastBoxFrames[slot] =
                        [NSValue valueWithCGRect:boxRect];
                }
                newMask |= 1;
                if (!(prevMask & 1)) {
                    [self fastInvokeOnMainTarget:boxView
                                        selector:setHiddenSEL
                                       signature:self.sigSetHidden
                                         argData:&noVal
                                         argSize:sizeof(noVal)];
                }
            } else if (prevMask & 1) {
                [self fastInvokeOnMainTarget:boxView
                                    selector:setHiddenSEL
                                   signature:self.sigSetHidden
                                     argData:&yesVal
                                     argSize:sizeof(yesVal)];
            }

            BOOL drawHealth = [data[@"drawHealth"] boolValue];
            NSInteger hp = [data[@"hp"] integerValue];
            NSInteger maxHp = [data[@"maxHp"] integerValue];
            if (drawHealth && maxHp > 0) {
                CGFloat ratio =
                    OverlayClamp((CGFloat)hp / (CGFloat)maxHp, 0.0, 1.0);
                CGFloat barW = MAX(bw, 34.0);
                CGFloat barX = bx + (bw - barW) * 0.5;
                CGFloat barY = by - 7.0;
                CGRect bgRect = CGRectMake(barX, barY, barW, 4.0);
                CGRect fillRect = CGRectMake(barX, barY, barW * ratio, 4.0);
                if (!(prevMask & 2) ||
                    !FrameNearlyEqual(
                        bgRect,
                        self.nativeLastHpBgFrames[slot].CGRectValue)) {
                    [self fastInvokeOnMainTarget:hpBg
                                        selector:setFrameSEL
                                       signature:self.sigSetFrame
                                         argData:&bgRect
                                         argSize:sizeof(bgRect)];
                    self.nativeLastHpBgFrames[slot] =
                        [NSValue valueWithCGRect:bgRect];
                }
                if (!(prevMask & 2) ||
                    !FrameNearlyEqual(
                        fillRect,
                        self.nativeLastHpFillFrames[slot].CGRectValue)) {
                    [self fastInvokeOnMainTarget:hpFill
                                        selector:setFrameSEL
                                       signature:self.sigSetFrame
                                         argData:&fillRect
                                         argSize:sizeof(fillRect)];
                    self.nativeLastHpFillFrames[slot] =
                        [NSValue valueWithCGRect:fillRect];
                }
                newMask |= 2;
                if (!(prevMask & 2)) {
                    [self fastInvokeOnMainTarget:hpBg
                                        selector:setHiddenSEL
                                       signature:self.sigSetHidden
                                         argData:&noVal
                                         argSize:sizeof(noVal)];
                    [self fastInvokeOnMainTarget:hpFill
                                        selector:setHiddenSEL
                                       signature:self.sigSetHidden
                                         argData:&noVal
                                         argSize:sizeof(noVal)];
                }
            } else if (prevMask & 2) {
                [self fastInvokeOnMainTarget:hpBg
                                    selector:setHiddenSEL
                                   signature:self.sigSetHidden
                                     argData:&yesVal
                                     argSize:sizeof(yesVal)];
                [self fastInvokeOnMainTarget:hpFill
                                    selector:setHiddenSEL
                                   signature:self.sigSetHidden
                                     argData:&yesVal
                                     argSize:sizeof(yesVal)];
            }

            BOOL drawName = [data[@"drawName"] boolValue];
            BOOL drawDist = [data[@"drawDistance"] boolValue];
            NSString *name = data[@"name"] ?: @"";
            CGFloat dist = [data[@"distance"] doubleValue];
            NSString *text = @"";
            if (drawName && name.length > 0 && drawDist) {
                text = [NSString stringWithFormat:@"%@ (%.0fm)", name, dist];
            } else if (drawName && name.length > 0) {
                text = name;
            } else if (drawDist) {
                text = [NSString stringWithFormat:@"%.0fm", dist];
            }
            if (text.length > 0 && setTextSEL) {
                if (![text isEqualToString:self.nativeLastTexts[slot]]) {
                    uint64_t rStr =
                        remote_NSString(self.remoteCall, text.UTF8String);
                    if (rStr) {
                        [self fastInvokeOnMainTarget:label
                                            selector:setTextSEL
                                           signature:self.sigSetText
                                             argData:&rStr
                                             argSize:sizeof(rStr)];
                        remote_msg(self.remoteCall, rStr,
                                   [self getSelector:"release"], 0, 0, 0, 0);
                    }
                    self.nativeLastTexts[slot] = text;
                }
                CGRect lblRect =
                    CGRectMake(bx + bw * 0.5 - 65.0, by - 22.0, 130.0, 13.0);
                if (!(prevMask & 4) ||
                    !FrameNearlyEqual(
                        lblRect,
                        self.nativeLastLabelFrames[slot].CGRectValue)) {
                    [self fastInvokeOnMainTarget:label
                                        selector:setFrameSEL
                                       signature:self.sigSetFrame
                                         argData:&lblRect
                                         argSize:sizeof(lblRect)];
                    self.nativeLastLabelFrames[slot] =
                        [NSValue valueWithCGRect:lblRect];
                }
                newMask |= 4;
                if (!(prevMask & 4)) {
                    [self fastInvokeOnMainTarget:label
                                        selector:setHiddenSEL
                                       signature:self.sigSetHidden
                                         argData:&noVal
                                         argSize:sizeof(noVal)];
                }
            } else if (prevMask & 4) {
                [self fastInvokeOnMainTarget:label
                                    selector:setHiddenSEL
                                   signature:self.sigSetHidden
                                     argData:&yesVal
                                     argSize:sizeof(yesVal)];
            }

            self.nativeSlotMasks[slot] = @(newMask);
            slot++;
        }

        self.hadVisibleNativeSlot = (slot > 0);
        for (NSUInteger i = slot; i < kMaxNativeESPSlots; i++) {
            [self hideNativeSlot:i];
        }
        return YES;
    } @finally {
        [self popRemoteAutoreleasePool:pool];
    }
    }
}

- (void)clearNativeSpringBoardTargets {
    @synchronized(self) {
        uint64_t pool = [self pushRemoteAutoreleasePool];
        @try {
            self.hadVisibleNativeSlot = NO;
            for (NSUInteger i = 0; i < kMaxNativeESPSlots; i++) {
                [self hideNativeSlot:i];
            }
        } @finally {
            [self popRemoteAutoreleasePool:pool];
        }
    }
}

#pragma mark - Update overlay targets

+ (BOOL)broadcastPureExternalTargets:(NSArray<NSDictionary *> *)targets {
    NSMutableArray<NSDictionary *> *jsonTargets =
        [NSMutableArray arrayWithCapacity:targets.count];

    for (NSUInteger i = 0; i < targets.count; i++) {
        NSDictionary *data = targets[i];

        NSMutableDictionary *target = [NSMutableDictionary dictionary];
        NSNumber *idVal = data[@"id"] ?: @0;
        target[@"id"] =
            [NSString stringWithFormat:@"0x%llx", idVal.unsignedLongLongValue];
        target[@"name"] = data[@"name"] ?: @"";
        target[@"sx"] = data[@"sx"] ?: @0;
        target[@"sy"] = data[@"sy"] ?: @0;
        target[@"headX"] = data[@"headX"] ?: @0;
        target[@"headY"] = data[@"headY"] ?: @0;
        target[@"footX"] = data[@"footX"] ?: @0;
        target[@"footY"] = data[@"footY"] ?: @0;
        target[@"distance"] = data[@"distance"] ?: @0;
        target[@"visible"] = data[@"visible"] ?: @NO;
        target[@"onScreen"] = data[@"onScreen"] ?: @NO;
        target[@"drawLine"] = data[@"drawLine"] ?: @NO;
        target[@"drawHealth"] = data[@"drawHealth"] ?: @NO;
        target[@"drawName"] = data[@"drawName"] ?: @NO;
        target[@"drawDistance"] = data[@"drawDistance"] ?: @YES;
        target[@"hp"] = data[@"hp"] ?: @0;
        target[@"maxHp"] = data[@"maxHp"] ?: @0;

        BOOL hasBox = [data[@"hasBox"] boolValue];
        CGFloat boxW = [data[@"boxW"] doubleValue];
        CGFloat boxH = [data[@"boxH"] doubleValue];
        if (hasBox && boxW > 0.0 && boxH > 0.0) {
            target[@"box"] = @{
                @"x" : data[@"boxX"] ?: @0,
                @"y" : data[@"boxY"] ?: @0,
                @"w" : data[@"boxW"] ?: @0,
                @"h" : data[@"boxH"] ?: @0
            };
        }

        [jsonTargets addObject:target];
    }

    NSDictionary *payload = @{@"type" : @"targets", @"targets" : jsonTargets};
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload
                                                       options:0
                                                         error:nil];
    if (jsonData.length == 0) {
        return NO;
    }

    [[OverlayWebSocketServer sharedServer] broadcastTextData:jsonData];
    return YES;
}

+ (void)clearPureExternalTargets {
    [[OverlayWebSocketServer sharedServer] broadcastText:@"[]"];
}

- (BOOL)updateOverlayTargets:(NSArray<NSDictionary *> *)targets {
    if (!self.isOverlayReady) {
        return NO;
    }
    if (self.springBoardMode) {
        return [self updateNativeSpringBoardTargets:targets];
    }
    if (!self.webView) {
        return NO;
    }
    return [RemoteWebViewOverlay broadcastPureExternalTargets:targets];
}

#pragma mark - Clear targets

- (BOOL)clearTargets {
    if (!self.isOverlayReady)
        return NO;
    if (self.springBoardMode) {
        [self clearNativeSpringBoardTargets];
        return YES;
    }
    if (!self.webView)
        return NO;

    [[OverlayWebSocketServer sharedServer] broadcastText:@"[]"];
    LOG(@"[RemoteWebViewOverlay] Targets cleared");
    return YES;
}

@end
