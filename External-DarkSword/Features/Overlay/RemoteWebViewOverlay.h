//
//  RemoteWebViewOverlay.h
//  External-DarkSword
//
//  Created by Le Tien Dat on 8/25/26.
//

#import "../../Core/TaskRop/RemoteCall.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef uint64_t RemoteObjectRef;

@interface RemoteWebViewOverlay : NSObject

@property(nonatomic, assign, readonly) RemoteCall *remoteCall;
@property(nonatomic, assign, readonly) BOOL springBoardMode;
@property(nonatomic, assign, readonly) RemoteObjectRef window;
@property(nonatomic, assign, readonly) CGFloat cachedScreenWidth;
@property(nonatomic, assign, readonly) CGFloat cachedScreenHeight;
@property(nonatomic, assign, readonly) BOOL isOverlayReady;
@property(nonatomic, assign) BOOL manualFlip180;

- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall;
- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall
                   springBoardMode:(BOOL)springBoardMode;
- (BOOL)setupBaseOverlay;
- (void)teardownOverlay;
- (BOOL)updateOverlayTargets:(NSArray<NSDictionary *> *)targets;
- (BOOL)clearTargets;
- (void)setOverlayMenuVisible:(BOOL)visible;
- (void)toggleOverlayMenu;
- (void)setOverlayFloatButtonPositionX:(CGFloat)xRatio y:(CGFloat)yRatio;
- (void)refreshOverlayLayout;
- (void)tickBannerIfNeeded;
- (void)updateManualFlip180:(BOOL)flip180;

+ (BOOL)broadcastPureExternalTargets:(NSArray<NSDictionary *> *)targets;
+ (void)clearPureExternalTargets;

@end

NS_ASSUME_NONNULL_END
