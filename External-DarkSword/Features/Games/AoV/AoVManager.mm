//
//  AoVManager.mm
//  External-DarkSword
//
//  Created by Le Tien Dat on 8/6/26.
//

#import "AoVManager.h"
#import "../../../App/Configuration/Macros.h"
#import "../../../App/Notifications/AppNotifications.h"
#import "../../../App/Support/helper.h"
#import "../../../Core/utils.h"
extern "C" void ds_log_msg(const char *message);
#import "../../Overlay/OverlayWebSocketServer.h"
#import "../../Overlay/RemoteWebViewOverlay.h"
#import "../../Unity/VInt3.h"
#import "../../Unity/Vector3.h"
#import "AoVOffset.h"
#import "AoVUtils.h"
#import "Heroes/AoVHeroNameResolver.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <unordered_set>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

@interface AoVEntitySnapshot : NSObject

@property(nonatomic, assign) uint64_t actorAddress;
@property(nonatomic, assign) Vector3 position;
@property(nonatomic, assign) NSInteger health;
@property(nonatomic, assign) NSInteger maxHealth;
@property(nonatomic, copy) NSString *name;

@property(nonatomic, assign) CGFloat screenX;
@property(nonatomic, assign) CGFloat screenY;
@property(nonatomic, assign) CGFloat headX;
@property(nonatomic, assign) CGFloat headY;
@property(nonatomic, assign) CGFloat footX;
@property(nonatomic, assign) CGFloat footY;
@property(nonatomic, assign) CGFloat distance;

@property(nonatomic, assign) BOOL visible;
@property(nonatomic, assign) BOOL onScreen;

/// Bounding box in screen coordinates (Player Box ESP).
@property(nonatomic, assign) CGFloat boxX;
@property(nonatomic, assign) CGFloat boxY;
@property(nonatomic, assign) CGFloat boxW;
@property(nonatomic, assign) CGFloat boxH;

@end

@implementation AoVEntitySnapshot
@end

@interface AoVManager ()
@property(nonatomic, assign) BOOL isRunning;
@property(nonatomic, assign) uint64_t unityFrameworkBase;
@property(nonatomic, copy) NSData *viewProjectionData;
@property(nonatomic, copy) NSArray<AoVEntitySnapshot *> *entitySnapshots;
@property(nonatomic, readwrite) BOOL hasValidFrame;
@property(nonatomic, assign) BOOL cameraHeightApplyPending;
@property(nonatomic, assign) BOOL cameraHeightApplyInFlight;
@property(nonatomic, assign) NSInteger cameraHeightApplyCooldownFrames;
@property(nonatomic, assign) BOOL isCameraBattleActive;
@property(nonatomic, assign) uint64_t cameraWorkGeneration;
@property(nonatomic, assign) NSTimeInterval nextBattlePollTime;
@property(nonatomic, assign) NSTimeInterval nextHackMapApplyTime;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *hackMapMarkers;
@property(nonatomic, assign) NSTimeInterval nextOverlayRetryTime;
@property(nonatomic, assign) NSInteger overlayRetryCount;
@property(nonatomic, assign) BOOL loggedBattleActive;
@property(nonatomic, assign) NSTimeInterval nextProbeLogTime;
@property(nonatomic, assign) NSInteger probeLogCount;
@property(nonatomic, assign) BOOL loggedIl2CppProbe;
@property(nonatomic, assign) uintptr_t cachedCameraStaticFields;
@property(nonatomic, assign) uintptr_t cachedCameraClass;
@property(nonatomic, assign) NSTimeInterval nextCameraScanTime;
@property(nonatomic, assign) NSInteger cameraScanAttempts;
@property(nonatomic, assign) BOOL hadActorManagerLastFrame;
@property(nonatomic, strong, nullable) RemoteWebViewOverlay *remoteWebViewOverlay;

- (void)notifyCameraHeightChangedWithRemoteCall:(RemoteCall *)remoteCall
                                   cameraSystem:(uintptr_t)cameraSystem;
- (BOOL)shouldRunCameraWorkForCall:(RemoteCall *)remoteCall
                  cameraGeneration:(uint64_t)cameraGeneration;
- (void)refreshCameraBattleActivityIfNeededForRemoteCall:
    (RemoteCall *)remoteCall;
- (void)updateHackMapWithRemoteCall:(RemoteCall *)remoteCall;
- (void)applyHackMapToActorList:(uintptr_t)actors
                          limit:(int)limit
                       hostCamp:(int)hostCamp
                     remoteCall:(RemoteCall *)remoteCall
                           kind:(const char *)kind;
- (void)restoreHackMapMarkersWithRemoteCall:(RemoteCall *)remoteCall;
@end

static const NSInteger kCameraHeightApplyCooldownFrames = 30;
static const NSTimeInterval kBattlePollInterval = 0.5;
static const NSTimeInterval kHackMapApplyInterval = 1;
static constexpr int kMaxHackMapHeroes = 20;
static constexpr int kMaxHackMapWorldActors = 128;

@implementation AoVManager

- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall {
    return [self initWithRemoteCall:remoteCall overlayRemoteCall:nil];
}

- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall
                 overlayRemoteCall:(nullable RemoteCall *)overlayRemoteCall {
    self = [super init];
    if (self) {
        [[AoVHeroNameResolver sharedResolver] loadFromRemote];
        _remoteCall = remoteCall;
        _overlayRemoteCall = overlayRemoteCall;
        _cameraHeight = -1.0f;
        _isESPEnabled = YES;
        _isHackMapEnabled = NO;
        _readOnlySafeMode = YES;
        _pureExternalMode = NO;
        _showsLine = YES;
        _showsBox = YES;
        _showsHealth = YES;
        _showsName = YES;
        _showsDistance = YES;
        _espFlip180 = NO;
        _isRunning = NO;
        _entitySnapshots = @[];
        _viewProjectionData = [NSData data];
        _cameraHeightApplyPending = NO;
        _cameraHeightApplyInFlight = NO;
        _cameraHeightApplyCooldownFrames = 0;
        _isCameraBattleActive = NO;
        _cameraWorkGeneration = 0;
        _nextBattlePollTime = 0.0;
        _nextHackMapApplyTime = 0.0;
        _nextOverlayRetryTime = 0.0;
        _overlayRetryCount = 0;
        _hackMapMarkers = [NSMutableSet set];

        [self registerNotification];
    }
    return self;
}

- (uint64_t)getRealOffset:(uint64_t)offset {
    return self.unityFrameworkBase + offset;
}

- (uint64_t)getRealOffsetWithBinary:(uint64_t)baseBinary
                             offset:(uint64_t)offset {
    return baseBinary + offset;
}

- (void)runLoop {
    if (!self.remoteCall || self.isRunning)
        return;

    self.isRunning = YES;
    @synchronized(self) {
        self.isCameraBattleActive = NO;
        self.cameraWorkGeneration++;
        self.nextBattlePollTime = 0.0;
    }
    LOG(@"[AoV] Starting external snapshot loop...");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
      while (self.isRunning && self.remoteCall) {
          @autoreleasepool {
              if (self.unityFrameworkBase == 0) {
                  self.unityFrameworkBase = [self getUnityFrameworkBaseAddress];
                  if (self.unityFrameworkBase != 0) {
                      LOG(@"[AoV] UnityFramework base: 0x%llx",
                          self.unityFrameworkBase);
                      uint32_t magic = ReadMemorySafe<uint32_t>(
                          self.remoteCall, self.unityFrameworkBase);
                      char msg[112];
                      snprintf(msg, sizeof(msg),
                               "[AoV] UnityFramework base=0x%llx magic=0x%x",
                               self.unityFrameworkBase, magic);
                      ds_log_msg(msg);
                  }
              }
              if (self.unityFrameworkBase != 0) {
                  if (self.pureExternalMode) {
                      OverlayWebSocketServer *ws =
                          [OverlayWebSocketServer sharedServer];
                      ws.allowRemoteClients = NO;
                      (void)[ws start];
                  } else if (!self.remoteWebViewOverlay.isOverlayReady) {
                      RemoteCall *overlayCall = self.overlayRemoteCall;
                      NSTimeInterval now =
                          [NSDate timeIntervalSinceReferenceDate];
                      if (overlayCall && !overlayCall.isKernelOnly &&
                          self.overlayRetryCount < 5 &&
                          now >= self.nextOverlayRetryTime) {
                          if (!self.remoteWebViewOverlay) {
                              self.remoteWebViewOverlay =
                                  [[RemoteWebViewOverlay alloc]
                                      initWithRemoteCall:overlayCall
                                         springBoardMode:YES];
                          }
                          self.remoteWebViewOverlay.manualFlip180 =
                              self.espFlip180;
                          if ([self.remoteWebViewOverlay setupBaseOverlay]) {
                              LOG(@"[AoV] SpringBoard full-screen overlay ready.");
                              ds_log_msg("[SB] SpringBoard overlay ready");
                          } else {
                              self.overlayRetryCount++;
                              self.nextOverlayRetryTime = now + 2.0;
                              LOG(@"[AoV] SpringBoard overlay setup failed, "
                                  @"will retry.");
                              ds_log_msg("[SB] SpringBoard overlay setup failed");
                          }
                      } else if (!overlayCall || overlayCall.isKernelOnly) {
                          OverlayWebSocketServer *ws =
                              [OverlayWebSocketServer sharedServer];
                          ws.allowRemoteClients = NO;
                          (void)[ws start];
                      }
                  } else {
                      [self.remoteWebViewOverlay tickBannerIfNeeded];
                  }

                  if (self.isESPEnabled) {
                      [self updateSnapshot:self.remoteCall];
                  }
              }
          }
          usleep(33000);
      }
      LOG(@"[AoV] Snapshot loop stopped.");
    });
}

static bool ReadRemoteCString(RemoteCall *remoteCall, uint64_t addr, char *out,
                              size_t outSize) {
    if (!remoteCall || !out || outSize < 2 || !validOffsetPtr(addr)) {
        if (out && outSize > 0)
            out[0] = '\0';
        return false;
    }
    memset(out, 0, outSize);
    if (![remoteCall remoteRead:addr to:out size:(outSize - 1)]) {
        out[0] = '\0';
        return false;
    }
    out[outSize - 1] = '\0';
    return out[0] >= 0x20 && out[0] <= 0x7E;
}

static uintptr_t VerifyCameraClassInstance(RemoteCall *remoteCall,
                                           uintptr_t camCls,
                                           uintptr_t *outStaticFields) {
    if (!checkValidPointer64bits(camCls))
        return 0;

    static const uint64_t kParentOffsets[] = {0x58, 0x50, 0x60, 0};
    for (uint64_t parOff : kParentOffsets) {
        uintptr_t targetCls =
            (parOff == 0) ? camCls
                          : ReadMemorySafe<uintptr_t>(remoteCall, camCls + parOff);
        if (!checkValidPointer64bits(targetCls))
            continue;
        uintptr_t sf = ReadMemorySafe<uintptr_t>(
            remoteCall, targetCls + kIl2CppClass_StaticFields);
        if (!checkValidPointer64bits(sf))
            continue;
        uintptr_t inst = ReadMemorySafe<uintptr_t>(remoteCall, sf);
        if (!checkValidPointer64bits(inst))
            continue;
        uintptr_t instCls = ReadMemorySafe<uintptr_t>(remoteCall, inst);
        if (instCls == camCls) {
            if (outStaticFields)
                *outStaticFields = sf;
            return inst;
        }
    }
    return 0;
}

static bool ReadUnityDataRange(RemoteCall *remoteCall, uint64_t base,
                               uint64_t *outStart, uint64_t *outEnd) {
    if (!remoteCall || !base)
        return false;
    uint8_t hdrBuf[8192] = {};
    if (![remoteCall remoteRead:base to:hdrBuf size:sizeof(hdrBuf)])
        return false;

    const struct mach_header_64 *mh = (const struct mach_header_64 *)hdrBuf;
    if (mh->magic != MH_MAGIC_64)
        return false;

    uint64_t textVmAddr = 0;
    bool hasText = false;
    uint64_t dataVmStart = UINT64_MAX;
    uint64_t dataVmEnd = 0;

    uint32_t offset = sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if (offset + sizeof(struct load_command) > sizeof(hdrBuf))
            break;
        const struct load_command *lc =
            (const struct load_command *)(hdrBuf + offset);
        if (lc->cmdsize < sizeof(struct load_command) ||
            offset + lc->cmdsize > sizeof(hdrBuf)) {
            break;
        }
        if (lc->cmd == LC_SEGMENT_64 &&
            lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg =
                (const struct segment_command_64 *)(hdrBuf + offset);
            if (strncmp(seg->segname, "__TEXT", 16) == 0) {
                textVmAddr = seg->vmaddr;
                hasText = true;
            } else if (strncmp(seg->segname, "__DATA", 16) == 0 ||
                       strncmp(seg->segname, "__DATA_DIRTY", 16) == 0) {
                if (seg->vmsize > 0) {
                    if (seg->vmaddr < dataVmStart)
                        dataVmStart = seg->vmaddr;
                    if (seg->vmaddr + seg->vmsize > dataVmEnd)
                        dataVmEnd = seg->vmaddr + seg->vmsize;
                }
            }
        }
        offset += lc->cmdsize;
    }

    if (!hasText || dataVmEnd <= dataVmStart)
        return false;

    uint64_t slide = base - textVmAddr;
    if (outStart)
        *outStart = slide + dataVmStart;
    if (outEnd)
        *outEnd = slide + dataVmEnd;
    return true;
}

- (uintptr_t)scanRangeForCameraSystem:(RemoteCall *)remoteCall
                                start:(uint64_t)startAddr
                                  end:(uint64_t)endAddr
                           seenValues:(std::unordered_set<uint64_t> &)seenVals
                          seenClasses:(std::unordered_set<uint64_t> &)seenClss {
    const uint64_t kPageSize = 0x4000ULL;
    const uint64_t kMinPtr = 0x100000000ULL;
    const uint64_t kMaxPtr = 0x800000000ULL;

    std::vector<uint64_t> pageBuf(kPageSize / sizeof(uint64_t));
    uint64_t alignedStart = startAddr & ~(kPageSize - 1ULL);
    uint64_t alignedEnd = (endAddr + kPageSize - 1ULL) & ~(kPageSize - 1ULL);

    for (uint64_t page = alignedStart; page < alignedEnd; page += kPageSize) {
        if (seenVals.size() > 1500)
            break;
        if (![remoteCall remoteRead:page to:pageBuf.data() size:kPageSize])
            continue;

        for (size_t idx = 0; idx < pageBuf.size(); idx++) {
            uint64_t val = pageBuf[idx];
            if ((val & 7ULL) != 0 || val < kMinPtr || val >= kMaxPtr)
                continue;
            if (!seenVals.insert(val).second)
                continue;

            uint64_t hdr[6] = {};
            if (![remoteCall remoteRead:val to:hdr size:sizeof(hdr)])
                continue;

            // Case A: val is Il2CppClass*
            uint64_t namePtr = hdr[2];
            if (namePtr >= kMinPtr && namePtr < kMaxPtr &&
                (hdr[0] & 7ULL) == 0 && hdr[0] >= kMinPtr &&
                hdr[0] < kMaxPtr) {
                char nameBuf[20] = {};
                if (ReadRemoteCString(remoteCall, namePtr, nameBuf,
                                      sizeof(nameBuf)) &&
                    strcmp(nameBuf, "CameraSystem") == 0) {
                    uintptr_t sf = 0;
                    uintptr_t inst =
                        VerifyCameraClassInstance(remoteCall, val, &sf);
                    if (inst != 0) {
                        self.cachedCameraStaticFields = sf;
                        self.cachedCameraClass = val;
                        char msg[160];
                        snprintf(msg, sizeof(msg),
                                 "[AoV] camResolve(cls): rva=0x%llx sf=0x%llx "
                                 "inst=0x%llx",
                                 (unsigned long long)((page + idx * 8ULL) -
                                                      self.unityFrameworkBase),
                                 (unsigned long long)sf,
                                 (unsigned long long)inst);
                        ds_log_msg(msg);
                        return inst;
                    }
                }
            }

            // Case B: val is MethodInfo* (klass at +0x20)
            uint64_t cls = hdr[4];
            if (cls != val && (cls & 7ULL) == 0 && cls >= kMinPtr &&
                cls < kMaxPtr && seenClss.insert(cls).second) {
                uint64_t clsHdr[3] = {};
                if (![remoteCall remoteRead:cls to:clsHdr size:sizeof(clsHdr)])
                    continue;
                uint64_t cNamePtr = clsHdr[2];
                char cName[24] = {};
                if (!ReadRemoteCString(remoteCall, cNamePtr, cName,
                                       sizeof(cName)))
                    continue;

                if (strcmp(cName, "CameraSystem") == 0) {
                    uintptr_t sf = 0;
                    uintptr_t inst =
                        VerifyCameraClassInstance(remoteCall, cls, &sf);
                    if (inst != 0) {
                        self.cachedCameraStaticFields = sf;
                        self.cachedCameraClass = cls;
                        char msg[160];
                        snprintf(msg, sizeof(msg),
                                 "[AoV] camResolve(mi): rva=0x%llx sf=0x%llx "
                                 "inst=0x%llx",
                                 (unsigned long long)((page + idx * 8ULL) -
                                                      self.unityFrameworkBase),
                                 (unsigned long long)sf,
                                 (unsigned long long)inst);
                        ds_log_msg(msg);
                        return inst;
                    }
                } else if (strstr(cName, "Singleton") != NULL) {
                    uintptr_t rgctx = ReadMemorySafe<uintptr_t>(
                        remoteCall, cls + kIl2CppClass_RgctxData);
                    uintptr_t closed =
                        checkValidPointer64bits(rgctx)
                            ? ReadMemorySafe<uintptr_t>(
                                  remoteCall, rgctx + kRgctx_ClosedClass)
                            : 0;
                    uintptr_t candidates[2] = {closed, cls};
                    for (uintptr_t cand : candidates) {
                        if (!checkValidPointer64bits(cand))
                            continue;
                        uintptr_t sf = ReadMemorySafe<uintptr_t>(
                            remoteCall, cand + kIl2CppClass_StaticFields);
                        if (!checkValidPointer64bits(sf))
                            continue;
                        uintptr_t inst =
                            ReadMemorySafe<uintptr_t>(remoteCall, sf);
                        if (!checkValidPointer64bits(inst))
                            continue;
                        uintptr_t instCls =
                            ReadMemorySafe<uintptr_t>(remoteCall, inst);
                        if (!checkValidPointer64bits(instCls))
                            continue;
                        uintptr_t iNamePtr = ReadMemorySafe<uintptr_t>(
                            remoteCall, instCls + 0x10);
                        char iName[20] = {};
                        if (ReadRemoteCString(remoteCall, iNamePtr, iName,
                                              sizeof(iName)) &&
                            strcmp(iName, "CameraSystem") == 0) {
                            self.cachedCameraStaticFields = sf;
                            self.cachedCameraClass = instCls;
                            char msg[160];
                            snprintf(
                                msg, sizeof(msg),
                                "[AoV] camResolve(sg): rva=0x%llx sf=0x%llx "
                                "inst=0x%llx",
                                (unsigned long long)((page + idx * 8ULL) -
                                                     self.unityFrameworkBase),
                                (unsigned long long)sf,
                                (unsigned long long)inst);
                            ds_log_msg(msg);
                            return inst;
                        }
                    }
                }
            }
        }
    }
    return 0;
}

- (uintptr_t)fetchCameraSystem:(RemoteCall *)remoteCall {
    return [self fetchCameraSystem:remoteCall canScan:NO];
}

- (uintptr_t)fetchCameraSystem:(RemoteCall *)remoteCall canScan:(BOOL)canScan {
    if (!remoteCall || self.unityFrameworkBase == 0)
        return 0;

    if (self.cachedCameraStaticFields != 0) {
        uintptr_t inst = ReadMemorySafe<uintptr_t>(
            remoteCall, self.cachedCameraStaticFields);
        if (checkValidPointer64bits(inst)) {
            if (self.cachedCameraClass == 0 ||
                ReadMemorySafe<uintptr_t>(remoteCall, inst) ==
                    self.cachedCameraClass) {
                return inst;
            }
        }
        return 0;
    }

    uintptr_t direct =
        MonoSingleton_CameraSystem(remoteCall, self.unityFrameworkBase);
    if (checkValidPointer64bits(direct))
        return direct;

    if (!canScan)
        return 0;

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.cameraScanAttempts >= 6 || now < self.nextCameraScanTime)
        return 0;

    self.nextCameraScanTime = now + 3.0;
    self.cameraScanAttempts++;

    uint64_t dataStart = 0;
    uint64_t dataEnd = 0;
    bool hasData = ReadUnityDataRange(remoteCall, self.unityFrameworkBase,
                                      &dataStart, &dataEnd);
    if (!self.loggedIl2CppProbe) {
        self.loggedIl2CppProbe = YES;
        uintptr_t btl =
            Singleton_CBattleSystem(remoteCall, self.unityFrameworkBase);
        uintptr_t kyr =
            MonoSingleton_KyriosFramework(remoteCall, self.unityFrameworkBase);
        uintptr_t act =
            GetActorManager(remoteCall, self.unityFrameworkBase);
        char btlName[28] = "-";
        char kyrName[28] = "-";
        char actName[28] = "-";
        char parName[28] = "-";
        if (checkValidPointer64bits(btl)) {
            uintptr_t bCls = ReadMemorySafe<uintptr_t>(remoteCall, btl);
            uintptr_t bNamePtr =
                checkValidPointer64bits(bCls)
                    ? ReadMemorySafe<uintptr_t>(remoteCall, bCls + 0x10)
                    : 0;
            ReadRemoteCString(remoteCall, bNamePtr, btlName, sizeof(btlName));
        }
        if (checkValidPointer64bits(kyr)) {
            uintptr_t kCls = ReadMemorySafe<uintptr_t>(remoteCall, kyr);
            uintptr_t kNamePtr =
                checkValidPointer64bits(kCls)
                    ? ReadMemorySafe<uintptr_t>(remoteCall, kCls + 0x10)
                    : 0;
            ReadRemoteCString(remoteCall, kNamePtr, kyrName, sizeof(kyrName));
            uintptr_t kPar =
                checkValidPointer64bits(kCls)
                    ? ReadMemorySafe<uintptr_t>(remoteCall, kCls + 0x58)
                    : 0;
            uintptr_t pNamePtr =
                checkValidPointer64bits(kPar)
                    ? ReadMemorySafe<uintptr_t>(remoteCall, kPar + 0x10)
                    : 0;
            ReadRemoteCString(remoteCall, pNamePtr, parName, sizeof(parName));
        }
        if (checkValidPointer64bits(act)) {
            uintptr_t aCls = ReadMemorySafe<uintptr_t>(remoteCall, act);
            uintptr_t aNamePtr =
                checkValidPointer64bits(aCls)
                    ? ReadMemorySafe<uintptr_t>(remoteCall, aCls + 0x10)
                    : 0;
            ReadRemoteCString(remoteCall, aNamePtr, actName, sizeof(actName));
        }
        char msg[240];
        snprintf(msg, sizeof(msg),
                 "[AoV] live: btl=0x%llx('%s') kyr=0x%llx('%s'/'%s') act=0x%llx('%s')",
                 (unsigned long long)btl, btlName,
                 (unsigned long long)kyr, kyrName, parName,
                 (unsigned long long)act, actName);
        ds_log_msg(msg);

        uint64_t mi160 = ReadMemorySafe<uint64_t>(
            remoteCall, self.unityFrameworkBase + 0xD10C160ULL);
        uint64_t mi168 = ReadMemorySafe<uint64_t>(
            remoteCall, self.unityFrameworkBase + 0xD10C168ULL);
        uint64_t mi170 = ReadMemorySafe<uint64_t>(
            remoteCall, self.unityFrameworkBase + 0xD10C170ULL);
        uint64_t mi178 = ReadMemorySafe<uint64_t>(
            remoteCall, self.unityFrameworkBase + 0xD10C178ULL);
        uint64_t mi220 = ReadMemorySafe<uint64_t>(
            remoteCall, self.unityFrameworkBase + 0xD10C220ULL);
        char mmsg[192];
        snprintf(mmsg, sizeof(mmsg),
                 "[AoV] camMI: 160=0x%llx 168=0x%llx 170=0x%llx 178=0x%llx 220=0x%llx",
                 (unsigned long long)mi160, (unsigned long long)mi168,
                 (unsigned long long)mi170, (unsigned long long)mi178,
                 (unsigned long long)mi220);
        ds_log_msg(mmsg);
    }

    uint64_t band1Start = self.unityFrameworkBase + 0xD108000ULL;
    uint64_t band1End = self.unityFrameworkBase + 0xD114000ULL;
    uint64_t band2Start = self.unityFrameworkBase + 0xD100000ULL;
    uint64_t band2End = self.unityFrameworkBase + 0xD120000ULL;
    if (hasData) {
        band1Start = std::max(band1Start, dataStart);
        band1End = std::min(band1End, dataEnd);
        band2Start = std::max(band2Start, dataStart);
        band2End = std::min(band2End, dataEnd);
    }

    std::unordered_set<uint64_t> seenVals;
    std::unordered_set<uint64_t> seenClss;
    uintptr_t found = 0;
    if (band1End > band1Start) {
        found = [self scanRangeForCameraSystem:remoteCall
                                         start:band1Start
                                           end:band1End
                                    seenValues:seenVals
                                   seenClasses:seenClss];
    }
    if (found == 0 && band2End > band2Start) {
        found = [self scanRangeForCameraSystem:remoteCall
                                         start:band2Start
                                           end:band2End
                                    seenValues:seenVals
                                   seenClasses:seenClss];
    }
    if (found == 0) {
        char smsg[144];
        snprintf(smsg, sizeof(smsg),
                 "[AoV] camScan #%ld: vals=%zu clss=%zu b1=0x%llx..0x%llx",
                 (long)self.cameraScanAttempts, seenVals.size(),
                 seenClss.size(), (unsigned long long)band1Start,
                 (unsigned long long)band2End);
        ds_log_msg(smsg);
    }
    return found;
}

- (uintptr_t)fetchActorManager:(RemoteCall *)remoteCall {
    if (!self.actorManager) {
        self.actorManager =
            GetActorManager(remoteCall, self.unityFrameworkBase);
    }

    return self.actorManager;
}

- (void)stopLoop {
    self.isRunning = NO;
    [self.remoteWebViewOverlay teardownOverlay];
    self.remoteWebViewOverlay = nil;
    @synchronized(self) {
        self.isCameraBattleActive = NO;
        self.cameraWorkGeneration++;
        self.nextBattlePollTime = 0.0;
        self.nextHackMapApplyTime = 0.0;
        [self.hackMapMarkers removeAllObjects];
        self.cameraHeightApplyPending = NO;
        self.cameraHeightApplyCooldownFrames = 0;
        self.cachedCameraStaticFields = 0;
        self.cachedCameraClass = 0;
        self.cameraScanAttempts = 0;
        self.loggedIl2CppProbe = NO;
        self.hadActorManagerLastFrame = NO;
        self.entitySnapshots = @[];
        self.viewProjectionData = [NSData data];
        self.hasValidFrame = NO;
    }
}

- (void)setEspFlip180:(BOOL)espFlip180 {
    _espFlip180 = espFlip180;
    [self.remoteWebViewOverlay updateManualFlip180:espFlip180];
}

- (void)clearOverlayTargets {
    if (self.pureExternalMode) {
        [RemoteWebViewOverlay clearPureExternalTargets];
        return;
    }
    [self.remoteWebViewOverlay clearTargets];
}

- (void)setOverlayMenuVisible:(BOOL)visible {
    [self.remoteWebViewOverlay setOverlayMenuVisible:visible];
}

- (void)toggleOverlayMenu {
    [self.remoteWebViewOverlay toggleOverlayMenu];
}

- (void)setOverlayFloatButtonPositionX:(CGFloat)xRatio y:(CGFloat)yRatio {
    [self.remoteWebViewOverlay setOverlayFloatButtonPositionX:xRatio y:yRatio];
}

- (void)refreshOverlayLayout {
    [self.remoteWebViewOverlay refreshOverlayLayout];
}

- (void)updateCameraHeight:(RemoteCall *)remoteCall {
    (void)remoteCall;
    return;
}

- (void)updateCameraHeightDisabled:(RemoteCall *)remoteCall {
    if (YES) {
        return;
    }
    [self refreshCameraBattleActivityIfNeededForRemoteCall:remoteCall];

    @synchronized(self) {
        if (!self.isCameraBattleActive) {
            self.cameraSystem = 0;
            self.cameraHeightApplyPending = NO;
            self.cameraHeightApplyCooldownFrames = 0;
            return;
        }
    }

    uintptr_t cameraSystem = [self fetchCameraSystem:remoteCall
                                             canScan:hasActorNow];

    if (!checkValidPointer64bits(cameraSystem)) {
        self.cameraSystem = 0;
        @synchronized(self) {
            self.cameraHeightApplyPending = NO;
            self.cameraHeightApplyCooldownFrames = 0;
        }
        return;
    }

    BOOL cameraSystemChanged = self.cameraSystem != cameraSystem;
    self.cameraSystem = cameraSystem;

    float targetZoom = (float)self.cameraHeight;
    if (std::isfinite(targetZoom) && targetZoom >= 1.0f) {
        uintptr_t zoomRateAddress =
            cameraSystem + kCameraSystem_ZoomRateFromAge;
        float currentZoom = 0.0f;
        BOOL didReadZoom = [remoteCall remoteRead:zoomRateAddress
                                               to:&currentZoom
                                             size:sizeof(currentZoom)];
        BOOL hasValidCurrentZoom = didReadZoom && std::isfinite(currentZoom);
        BOOL zoomValueDiffers =
            hasValidCurrentZoom && fabsf(currentZoom - targetZoom) > 0.01f;

        BOOL didWriteCameraHeight = NO;
        if (!hasValidCurrentZoom || zoomValueDiffers || cameraSystemChanged) {
            WriteMemorySafe<float>(remoteCall, zoomRateAddress, targetZoom);
            didWriteCameraHeight = YES;
        }

        BOOL shouldNotifyCameraHeightChanged = NO;
        @synchronized(self) {
            if (self.cameraHeightApplyCooldownFrames > 0) {
                self.cameraHeightApplyCooldownFrames--;
            }

            if (didWriteCameraHeight || cameraSystemChanged) {
                self.cameraHeightApplyPending = YES;
            }

            BOOL isZoomSettled = hasValidCurrentZoom && !zoomValueDiffers;
            if (self.cameraHeightApplyPending && isZoomSettled &&
                self.cameraHeightApplyCooldownFrames <= 0 &&
                !self.cameraHeightApplyInFlight) {
                shouldNotifyCameraHeightChanged = YES;
                self.cameraHeightApplyInFlight = YES;
                self.cameraHeightApplyCooldownFrames =
                    kCameraHeightApplyCooldownFrames;
                self.cameraHeightApplyPending = NO;
            }
        }

        if (shouldNotifyCameraHeightChanged) {
            [self notifyCameraHeightChangedWithRemoteCall:remoteCall
                                             cameraSystem:cameraSystem];
        }
    }
}

- (void)refreshCameraBattleActivityIfNeededForRemoteCall:
    (RemoteCall *)remoteCall {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    @synchronized(self) {
        if (now < self.nextBattlePollTime)
            return;
        self.nextBattlePollTime = now + kBattlePollInterval;
    }

    BOOL isBattleActive = IsBattleActive(remoteCall, self.unityFrameworkBase);
    BOOL didChange = NO;
    @synchronized(self) {
        if (!self.isRunning || self.remoteCall != remoteCall)
            return;

        didChange = self.isCameraBattleActive != isBattleActive;
        self.isCameraBattleActive = isBattleActive;
        if (!isBattleActive) {
            self.cameraHeightApplyPending = NO;
            self.cameraHeightApplyCooldownFrames = 0;
            if (didChange)
                self.cameraWorkGeneration++;
        }
    }

    if (didChange) {
        LOG(@"[AoV] Camera writes %@ by battle gate.",
            isBattleActive ? @"enabled" : @"disabled");
    }
}

- (void)updateHackMapWithRemoteCall:(RemoteCall *)remoteCall {
    if (!remoteCall || self.readOnlySafeMode)
        return;

    BOOL isBattleActive = NO;
    @synchronized(self) {
        isBattleActive = self.isCameraBattleActive;
    }
    if (!isBattleActive) {
        @synchronized(self) {
            [self.hackMapMarkers removeAllObjects];
        }
        return;
    }

    if (YES) {
        return;
    }
    if (!self.isHackMapEnabled) {
        [self restoreHackMapMarkersWithRemoteCall:remoteCall];
        return;
    }

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    @synchronized(self) {
        if (now < self.nextHackMapApplyTime)
            return;
        self.nextHackMapApplyTime = now + kHackMapApplyInterval;
    }

    uintptr_t logicManager =
        GetLGameActorManager(remoteCall, self.unityFrameworkBase);
    if (!validOffsetPtr(logicManager))
        return;

    int hostCamp = GetHostCamp(remoteCall, self.unityFrameworkBase);
    if (hostCamp == 0)
        return;

    uintptr_t heroes = ReadMemorySafe<uintptr_t>(
        remoteCall, logicManager + kLGameActorMgr_HeroActors);
    uintptr_t monsters = ReadMemorySafe<uintptr_t>(
        remoteCall, logicManager + kLGameActorMgr_MonsterActors);
    uintptr_t soldiers = ReadMemorySafe<uintptr_t>(
        remoteCall, logicManager + kLGameActorMgr_SoldierActors);

    [self applyHackMapToActorList:heroes
                            limit:kMaxHackMapHeroes
                         hostCamp:hostCamp
                       remoteCall:remoteCall
                             kind:"hero"];
    [self applyHackMapToActorList:monsters
                            limit:kMaxHackMapWorldActors
                         hostCamp:hostCamp
                       remoteCall:remoteCall
                             kind:"monster"];
    [self applyHackMapToActorList:soldiers
                            limit:kMaxHackMapWorldActors
                         hostCamp:hostCamp
                       remoteCall:remoteCall
                             kind:"soldier"];
}

- (void)applyHackMapToActorList:(uintptr_t)actors
                          limit:(int)limit
                       hostCamp:(int)hostCamp
                     remoteCall:(RemoteCall *)remoteCall
                           kind:(const char *)kind {
    int actorCount = std::min(ReadRemoteListCount(remoteCall, actors), limit);
    for (int index = 0; index < actorCount; ++index) {
        uintptr_t actor = ReadRemotePoolHandleObject(remoteCall, actors, index);
        if (!validOffsetPtr(actor))
            continue;

        int actorCamp =
            ReadMemorySafe<int>(remoteCall, actor + kLActorRoot_Camp);
        if (actorCamp == hostCamp)
            continue;

        uintptr_t control = ReadMemorySafe<uintptr_t>(
            remoteCall, actor + kLActorRoot_ActorControl);
        bool dead = validOffsetPtr(control) &&
                    ReadMemorySafe<int>(remoteCall,
                                        control + kLObjWrapper_DeadState) == 1;
        if (dead)
            continue;

        uintptr_t horizon = ReadMemorySafe<uintptr_t>(
            remoteCall, actor + kLActorRoot_HorizonMarker);
        uintptr_t marker =
            FindHorizonCampMarkerForCamp(remoteCall, horizon, hostCamp);
        if (!validOffsetPtr(marker))
            continue;

        uint8_t forceShow = ReadMemorySafe<uint8_t>(
            remoteCall, marker + kHorizonCampMarker_IsForceShow);
        if (forceShow != 0)
            continue;

        bool didForceShow = WriteMemorySafe<uint8_t>(
            remoteCall, marker + kHorizonCampMarker_IsForceShow, 1);
        bool didScheduleRefresh =
            didForceShow &&
            WriteMemorySafe<int>(remoteCall,
                                 marker + kHorizonCampMarker_FadingCounter, 1);
        if (!didScheduleRefresh)
            continue;

        @synchronized(self) {
            [self.hackMapMarkers addObject:@(marker)];
        }
        LOG(@"[HackMap] reveal %s=0x%lx marker=0x%lx hostCamp=%d", kind, actor,
            marker, hostCamp);
    }
}

- (void)restoreHackMapMarkersWithRemoteCall:(RemoteCall *)remoteCall {
    NSArray<NSNumber *> *markers = nil;
    @synchronized(self) {
        if (self.hackMapMarkers.count == 0)
            return;
        markers = self.hackMapMarkers.allObjects;
        [self.hackMapMarkers removeAllObjects];
    }

    for (NSNumber *value in markers) {
        uintptr_t marker = (uintptr_t)value.unsignedLongLongValue;
        if (!validOffsetPtr(marker))
            continue;

        uint8_t forceShow = ReadMemorySafe<uint8_t>(
            remoteCall, marker + kHorizonCampMarker_IsForceShow);
        if (forceShow == 0)
            continue;

        bool didClear = WriteMemorySafe<uint8_t>(
            remoteCall, marker + kHorizonCampMarker_IsForceShow, 0);
        if (didClear) {
            WriteMemorySafe<int>(remoteCall,
                                 marker + kHorizonCampMarker_FadingCounter, 1);
        }
    }
}

- (BOOL)shouldRunCameraWorkForCall:(RemoteCall *)remoteCall
                  cameraGeneration:(uint64_t)cameraGeneration {
    @synchronized(self) {
        return self.isRunning && self.remoteCall == remoteCall &&
               self.isCameraBattleActive &&
               self.cameraWorkGeneration == cameraGeneration;
    }
}

- (void)showOverlay:(RemoteCall *)remoteCall {
    if (!self.pureExternalMode &&
        (!self.remoteWebViewOverlay.isOverlayReady ||
         !self.remoteWebViewOverlay)) {
        return;
    }

    NSMutableArray<NSDictionary *> *overlayTargets = [NSMutableArray array];

    for (AoVEntitySnapshot *entity in self.entitySnapshots) {

        BOOL hasBox = self.showsBox && entity.boxW > 0.0 && entity.boxH > 0.0;

        NSMutableDictionary *target = [NSMutableDictionary dictionary];
        target[@"id"] = @(entity.actorAddress);
        target[@"name"] = entity.name ?: @"";
        target[@"sx"] = @(entity.screenX);
        target[@"sy"] = @(entity.screenY);
        target[@"headX"] = @(entity.headX);
        target[@"headY"] = @(entity.headY);
        target[@"footX"] = @(entity.footX);
        target[@"footY"] = @(entity.footY);
        target[@"distance"] = @(entity.distance);
        target[@"visible"] = @(entity.visible);
        target[@"onScreen"] = @(entity.onScreen);
        target[@"drawLine"] = @(self.showsLine);
        target[@"drawBox"] = @(self.showsBox);
        target[@"drawHealth"] = @(self.showsHealth);
        target[@"drawName"] = @(self.showsName);
        target[@"drawDistance"] = @(self.showsDistance);
        target[@"hasBox"] = @(hasBox);
        target[@"boxX"] = @(entity.boxX);
        target[@"boxY"] = @(entity.boxY);
        target[@"boxW"] = @(entity.boxW);
        target[@"boxH"] = @(entity.boxH);
        target[@"hp"] = @(entity.health);
        target[@"maxHp"] = @(entity.maxHealth);

        [overlayTargets addObject:target];
    }

    if (self.pureExternalMode) {
        [RemoteWebViewOverlay broadcastPureExternalTargets:overlayTargets];
    } else {
        [self.remoteWebViewOverlay updateOverlayTargets:overlayTargets];
    }
}

- (void)updateSnapshot:(RemoteCall *)remoteCall {
    uintptr_t actorManager =
        GetActorManager(remoteCall, self.unityFrameworkBase);
    BOOL hasActorNow = checkValidPointer64bits(actorManager);
    if (hasActorNow && !self.hadActorManagerLastFrame) {
        self.nextCameraScanTime = 0.0;
    }
    self.hadActorManagerLastFrame = hasActorNow;

    uintptr_t cameraSystem = [self fetchCameraSystem:remoteCall
                                             canScan:hasActorNow];

    if (!checkValidPointer64bits(cameraSystem) || !hasActorNow) {
        BOOL wasValid = NO;
        @synchronized(self) {
            wasValid = self.hasValidFrame;
            self.hasValidFrame = NO;
            self.loggedBattleActive = NO;
        }
        if (wasValid) {
            [self clearOverlayTargets];
        }
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.probeLogCount < 8 && now >= self.nextProbeLogTime) {
            self.nextProbeLogTime = now + 5.0;
            self.probeLogCount++;
            uintptr_t battleSys =
                Singleton_CBattleSystem(remoteCall, self.unityFrameworkBase);
            uintptr_t kyrios =
                MonoSingleton_KyriosFramework(remoteCall, self.unityFrameworkBase);
            char msg[160];
            snprintf(msg, sizeof(msg),
                     "[AoV] probe: btl=0x%llx cam=0x%llx kyr=0x%llx act=0x%llx",
                     (unsigned long long)battleSys,
                     (unsigned long long)cameraSystem,
                     (unsigned long long)kyrios,
                     (unsigned long long)actorManager);
            ds_log_msg(msg);
            if (cameraSystem == 0) {
                uintptr_t mi = ReadMemorySafe<uintptr_t>(
                    remoteCall, self.unityFrameworkBase + kCameraSystem);
                uintptr_t cls =
                    validOffsetPtr(mi)
                        ? ReadMemorySafe<uintptr_t>(remoteCall,
                                                    mi + kMethodInfo_Klass)
                        : 0;
                uintptr_t sf =
                    validOffsetPtr(cls)
                        ? ReadMemorySafe<uintptr_t>(
                              remoteCall, cls + kIl2CppClass_StaticFields)
                        : 0;
                char cmsg[144];
                snprintf(cmsg, sizeof(cmsg),
                         "[AoV] camChain: mi=0x%llx cls=0x%llx sf=0x%llx",
                         (unsigned long long)mi, (unsigned long long)cls,
                         (unsigned long long)sf);
                ds_log_msg(cmsg);
            }
        }
        return;
    }

    float viewProjection[16] = {};
    if (!BuildMobaVPMatrix(remoteCall, cameraSystem, viewProjection)) {
        BOOL wasValid = NO;
        @synchronized(self) {
            wasValid = self.hasValidFrame;
            self.hasValidFrame = NO;
            self.loggedBattleActive = NO;
        }
        if (wasValid) {
            [self clearOverlayTargets];
        }
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.probeLogCount < 8 && now >= self.nextProbeLogTime) {
            self.nextProbeLogTime = now + 5.0;
            self.probeLogCount++;
            uintptr_t mobaCam = ReadMemorySafe<uintptr_t>(
                remoteCall, cameraSystem + kCameraSystem_MobaCamera);
            uintptr_t reqs =
                validOffsetPtr(mobaCam)
                    ? ReadMemorySafe<uintptr_t>(
                          remoteCall, mobaCam + kMobaCamera_Requirements)
                    : 0;
            uintptr_t camObj =
                validOffsetPtr(reqs)
                    ? ReadMemorySafe<uintptr_t>(
                          remoteCall, reqs + kMobaRequirement_Camera)
                    : 0;
            uintptr_t mainCam = ReadMemorySafe<uintptr_t>(
                remoteCall, cameraSystem + kCameraSystem_MainCamera);
            char msg[192];
            snprintf(msg, sizeof(msg),
                     "[AoV] probe: VP=0 cam=0x%llx moba=0x%llx cObj=0x%llx "
                     "mainC=0x%llx act=0x%llx",
                     (unsigned long long)cameraSystem,
                     (unsigned long long)mobaCam, (unsigned long long)camObj,
                     (unsigned long long)mainCam,
                     (unsigned long long)actorManager);
            ds_log_msg(msg);
        }
        return;
    }

    uintptr_t logicManager =
        GetLGameActorManager(remoteCall, self.unityFrameworkBase);
    uintptr_t visualHeroes = ReadMemorySafe<uintptr_t>(
        remoteCall, actorManager + kActorManager_HeroActors);
    uintptr_t logicHeroes =
        validOffsetPtr(logicManager)
            ? ReadMemorySafe<uintptr_t>(
                  remoteCall, logicManager + kLGameActorMgr_HeroActors)
            : 0;
    int visualCount = ReadRemoteListCount(remoteCall, visualHeroes);
    int logicCount = ReadRemoteListCount(remoteCall, logicHeroes);
    int loopCount = std::min(visualCount, 20);

    int hostCamp = GetHostCamp(remoteCall, self.unityFrameworkBase);
    uintptr_t hostCaptain = GetHostCaptain(remoteCall, self.unityFrameworkBase);
    if (hostCamp == 0 && validOffsetPtr(hostCaptain)) {
        hostCamp =
            ReadMemorySafe<int>(remoteCall, hostCaptain + kActorLinker_Camp);
    }
    if (visualCount > 0 && !self.loggedBattleActive) {
        self.loggedBattleActive = YES;
        char msg[128];
        snprintf(msg, sizeof(msg), "[AoV] battle active: heroes=%d camp=%d",
                 visualCount, hostCamp);
        ds_log_msg(msg);
    }
    Vector3 hostPosition = validOffsetPtr(hostCaptain)
                               ? ReadActorPosition(remoteCall, hostCaptain, 0)
                               : Vector3::zero();
    BOOL hasHostPosition = validOffsetPtr(hostCaptain);

    NSMutableArray<AoVEntitySnapshot *> *entities =
        [NSMutableArray arrayWithCapacity:(NSUInteger)std::max(loopCount, 0)];
    AoVHeroNameResolver *heroNameResolver =
        [AoVHeroNameResolver sharedResolver];
    for (int i = 0; i < loopCount; ++i) {
        uintptr_t actor =
            ReadRemotePoolHandleObject(remoteCall, visualHeroes, i);
        if (!validOffsetPtr(actor))
            continue;

        uintptr_t logicActor =
            i < logicCount
                ? ReadRemotePoolHandleObject(remoteCall, logicHeroes, i)
                : 0;
        bool isHost =
            actor == hostCaptain ||
            ReadMemorySafe<uint8_t>(remoteCall,
                                    actor + kActorLinker_IsHostControlled) != 0;
        int camp = ReadMemorySafe<int>(remoteCall, actor + kActorLinker_Camp);
        if (isHost || (hostCamp != 0 && camp == hostCamp))
            continue;

        uintptr_t actorControl = ReadMemorySafe<uintptr_t>(
            remoteCall, actor + kActorLinker_ActorControl);
        bool dead =
            validOffsetPtr(actorControl) &&
            ReadMemorySafe<int>(remoteCall,
                                actorControl + kObjLinkerWrapper_Behavior) == 1;
        if (!dead && validOffsetPtr(logicActor)) {
            uintptr_t logicControl = ReadMemorySafe<uintptr_t>(
                remoteCall, logicActor + kLActorRoot_ActorControl);
            dead = validOffsetPtr(logicControl) &&
                   ReadMemorySafe<int>(
                       remoteCall, logicControl + kLObjWrapper_DeadState) == 1;
        }
        if (dead)
            continue;

        int health = 0;
        int maxHealth = 0;
        uintptr_t valueComponent = ReadMemorySafe<uintptr_t>(
            remoteCall, actor + kActorLinker_ValueComponent);
        if (validOffsetPtr(valueComponent)) {
            health = ReadMemorySafe<int>(remoteCall,
                                         valueComponent + kValueLinker_ActorHp);
            maxHealth = ReadMemorySafe<int>(
                remoteCall, valueComponent + kValueLinker_ActorHpTotal);
        }
        if (health <= 0 && validOffsetPtr(logicActor)) {
            uintptr_t logicValue = ReadMemorySafe<uintptr_t>(
                remoteCall, logicActor + kLActorRoot_ValueComponent);
            if (validOffsetPtr(logicValue)) {
                health = ReadCrypticInt32(
                    remoteCall, logicValue + kValueProperty_CurrentHp);
            }
        }
        if (health <= 0)
            continue;
        if (maxHealth < health)
            maxHealth = health;

        uintptr_t config = ReadMemorySafe<uintptr_t>(
            remoteCall, actor + kActorLinker_ObjLinker);
        int heroId = validOffsetPtr(config)
                         ? ReadMemorySafe<int>(remoteCall,
                                               config + kActorConfig_ConfigID)
                         : 0;

        AoVEntitySnapshot *entity = [AoVEntitySnapshot new];
        entity.actorAddress = actor;
        entity.position = ReadActorPosition(remoteCall, actor, logicActor);
        entity.health = health;
        entity.maxHealth = std::max(maxHealth, 1);
        entity.name = [heroNameResolver heroNameForID:heroId];
        entity.distance = hasHostPosition
                              ? Vector3::Distance(hostPosition, entity.position)
                              : 0.0f;

        CGFloat screenX = 0.0;
        CGFloat screenY = 0.0;

        CGFloat sw = self.pureExternalMode
                         ? MAX(kWidth, kHeight)
                         : self.remoteWebViewOverlay.cachedScreenWidth;
        CGFloat sh = self.pureExternalMode
                         ? MIN(kWidth, kHeight)
                         : self.remoteWebViewOverlay.cachedScreenHeight;
        if (sw <= 0 || sh <= 0) {
            sw = MAX(kWidth, kHeight);
            sh = MIN(kWidth, kHeight);
        }

        BOOL visible = ProjectToOverlayPoint(entity.position, viewProjection,
                                             sw, sh, &screenX, &screenY);
        if (!visible)
            continue;

        entity.visible = YES;
        entity.screenX = screenX;
        entity.screenY = screenY;
        entity.onScreen = IsScreenPointInside(screenX, screenY, sw, sh);

        static const float kActorHeightWorld = 2.0f;
        static const float kFootPaddingWorld = 0.08f;
        static const float kMaxCameraHeight = 10.0f;

        Vector3 headWorld =
            Vector3(entity.position.x, entity.position.y + kActorHeightWorld,
                    entity.position.z);
        Vector3 footWorld =
            Vector3(entity.position.x, entity.position.y + kFootPaddingWorld,
                    entity.position.z);

        CGFloat headSX = 0, headSY = 0, footSX = 0, footSY = 0;
        BOOL headOk = ProjectToOverlayPoint(headWorld, viewProjection, sw, sh,
                                            &headSX, &headSY);
        BOOL footOk = ProjectToOverlayPoint(footWorld, viewProjection, sw, sh,
                                            &footSX, &footSY);

        if (headOk && footOk) {
            entity.headX = headSX;
            entity.headY = headSY;
            entity.footX = footSX;
            entity.footY = footSY;

            CGFloat boxHeight = fabs(footSY - headSY);
            CGFloat boxWidth = boxHeight * 0.6;
            CGFloat camH = (CGFloat)self.cameraHeight;
            if (camH < 1.0)
                camH = 1.0;
            CGFloat boxPaddingY = 3.0 - (camH / kMaxCameraHeight) * 3.0;
            if (boxPaddingY < 0.0)
                boxPaddingY = 0.0;

            entity.boxX = screenX - boxWidth / 2.0;
            entity.boxY = headSY - boxPaddingY;
            entity.boxW = boxWidth;
            entity.boxH = boxHeight + boxPaddingY * 2.0;
        }

        [entities addObject:entity];
    }

    @synchronized(self) {
        self.viewProjectionData = [NSData dataWithBytes:viewProjection
                                                 length:sizeof(viewProjection)];
        self.entitySnapshots = [entities copy];
        self.hasValidFrame = YES;

        [self showOverlay:self.remoteCall];
    }
}

- (uint64_t)getUnityFrameworkBaseAddress {
    uint64_t all_image_info_addr =
        task_get_all_image_info_addr(self.remoteCall.taskAddr);
    static bool logged_base_diag = false;
    if (!logged_base_diag) {
        logged_base_diag = true;
        char msg[192];
        snprintf(msg, sizeof(msg),
                 "[AoV] task=0x%llx vmMap=0x%llx all_image=0x%llx",
                 self.remoteCall.taskAddr, self.remoteCall.vmMap,
                 all_image_info_addr);
        ds_log_msg(msg);
    }

    if (!validOffsetPtr(all_image_info_addr) && !self.remoteCall.isKernelOnly) {
        uint64_t task_info_addr = (uint64_t)dlsym(RTLD_DEFAULT, "task_info");
        uint64_t mach_task_self_addr =
            (uint64_t)dlsym(RTLD_DEFAULT, "mach_task_self_");

        if (task_info_addr && mach_task_self_addr) {
            uint32_t target_mach_task_self = 0;
            if ([self.remoteCall remoteRead:mach_task_self_addr
                                         to:&target_mach_task_self
                                       size:sizeof(target_mach_task_self)] &&
                target_mach_task_self != MACH_PORT_NULL) {
                uint64_t scratch_addr = [self.remoteCall trojanMem] + 0x1000;
                uint32_t count = TASK_DYLD_INFO_COUNT;
                if ([self.remoteCall remote_write:scratch_addr
                                             from:&count
                                             size:sizeof(count)]) {
                    uint64_t args[4] = {
                        target_mach_task_self,
                        TASK_DYLD_INFO,
                        scratch_addr + 8,
                        scratch_addr
                    };
                    uint64_t ret = [self.remoteCall
                        doRemoteCallStableWithTimeout:5
                                         functionName:(char *)"task_info"
                                      functionPointer:(void *)task_info_addr
                                                 args:args
                                             argCount:4];
                    if (ret == KERN_SUCCESS) {
                        [self.remoteCall remoteRead:(scratch_addr + 8)
                                                 to:&all_image_info_addr
                                               size:sizeof(all_image_info_addr)];
                    }
                }
            }
        }
    }

    if (!validOffsetPtr(all_image_info_addr)) {
        return 0;
    }

    /*
    Read all_image_info_addr + 0x0 => address of dyld_all_image_infos

    struct dyld_all_image_infos {
     uint32_t version;                // +0x00
     uint32_t infoArrayCount;         // +0x04
     uint64_t infoArray;              // +0x08, array of dyld_image_info
     ...
    };

    struct dyld_image_info {
     uint64_t imageLoadAddress;    // +0x00
     uint64_t imageFilePath;       // +0x08
     uint64_t imageFileModDate;    // +0x10
    };

    dyld_image_info => 8 (uint64_t) * 3 = 24 = 0x18 (size of object type
    dyld_image_info)
    */
    uint32_t infoArrayCount = 0;
    uint64_t infoArray = 0;
    BOOL readCount = [self.remoteCall remoteRead:(all_image_info_addr + 4)
                                              to:&infoArrayCount
                                            size:sizeof(infoArrayCount)];
    BOOL readArray = [self.remoteCall remoteRead:(all_image_info_addr + 8)
                                              to:&infoArray
                                            size:sizeof(infoArray)];

    static const uint32_t kMaxDyldImageCount = 3000;
    if (!readCount || !readArray || infoArrayCount == 0 ||
        infoArrayCount > kMaxDyldImageCount || !validOffsetPtr(infoArray)) {
        return 0;
    }

    static const uint64_t kDyldImageInfoSize = 0x18;
    for (uint32_t remaining = infoArrayCount; remaining > 0; --remaining) {
        uint32_t i = remaining - 1;
        if ((uint64_t)i > (UINT64_MAX - infoArray) / kDyldImageInfoSize) {
            break;
        }

        uint64_t entry = infoArray + (uint64_t)i * kDyldImageInfoSize;
        if (!validOffsetPtr(entry) || !validOffsetPtr(entry + 8))
            continue;

        uint64_t imageFilePathAddr = 0;
        uint64_t imageLoadAddress = 0;
        BOOL readLoadAddress =
            [self.remoteCall remoteRead:entry
                                     to:&imageLoadAddress
                                   size:sizeof(imageLoadAddress)];
        BOOL readPathAddress =
            [self.remoteCall remoteRead:(entry + 8)
                                     to:&imageFilePathAddr
                                   size:sizeof(imageFilePathAddr)];
        if (!readLoadAddress || !readPathAddress ||
            !validOffsetPtr(imageFilePathAddr))
            continue;

        char pathBuf[512] = {0};
        if (![self.remoteCall remoteRead:imageFilePathAddr
                                      to:pathBuf
                                    size:sizeof(pathBuf) - 1])
            continue;

        if (strstr(pathBuf, "UnityFramework")) {
            return imageLoadAddress;
        }
    }

    return 0;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// MARK: Notification

- (void)registerNotification {
    [[NSNotificationCenter defaultCenter]
        addObserver:self
           selector:@selector(cameraHeightDidChange)
               name:CameraHeightDidChange
             object:nil];
}

- (void)notifyCameraHeightChangedWithRemoteCall:(RemoteCall *)remoteCall
                                   cameraSystem:(uintptr_t)cameraSystem {
    uint64_t fn = [self getRealOffset:kOnCameraHeightChanged];

    if (!remoteCall || remoteCall.isKernelOnly ||
        !checkValidPointer64bits(fn) ||
        !checkValidPointer64bits(cameraSystem)) {
        @synchronized(self) {
            self.cameraHeightApplyInFlight = NO;
        }
        return;
    }

    uint64_t cameraGeneration = 0;
    uint64_t unityFrameworkBase = 0;
    @synchronized(self) {
        if (!self.isCameraBattleActive) {
            self.cameraHeightApplyInFlight = NO;
            return;
        }
        cameraGeneration = self.cameraWorkGeneration;
        unityFrameworkBase = self.unityFrameworkBase;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      @try {
          if ([self shouldRunCameraWorkForCall:remoteCall
                              cameraGeneration:cameraGeneration] &&
              IsBattleActive(remoteCall, unityFrameworkBase) &&
              [self fetchCameraSystem:remoteCall] == cameraSystem) {
              uint64_t args[1] = {cameraSystem};
              [remoteCall
                  doRemoteCallStableWithTimeout:5
                                   functionName:(char *)"OnCameraHeightChanged"
                                functionPointer:(void *)fn
                                           args:args
                                       argCount:ARRAY_LENGTH(args)];
          }
      } @finally {
          @synchronized(self) {
              self.cameraHeightApplyInFlight = NO;
          }
      }
    });
}

- (void)cameraHeightDidChange {
    @synchronized(self) {
        if (!self.isCameraBattleActive)
            return;
        self.cameraHeightApplyPending = YES;
        self.cameraHeightApplyCooldownFrames = 0;
    }
}

@end

NS_ASSUME_NONNULL_END
