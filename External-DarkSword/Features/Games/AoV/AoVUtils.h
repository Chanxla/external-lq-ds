//
//  Utils.h
//  External-DarkSword
//
//  Created by Le Tien Dat on 8/14/26.
//

#import "../../../App/Configuration/Macros.h"
#import "../../../App/Support/helper.h"
#import "../../../Core/TaskRop/RemoteCall.h"
#import "AoVOffset.h"

#include <cmath>
#include <cstdint>
#include <cstring>

static inline uintptr_t ReadSingletonFromClassCandidate(
    RemoteCall *remoteCall, uintptr_t klass, uintptr_t expectedInstanceKlass,
    uintptr_t *outStaticFields) {
    if (!remoteCall || !validOffsetPtr(klass))
        return 0;

    uintptr_t staticFields = ReadMemorySafe<uintptr_t>(
        remoteCall, klass + kIl2CppClass_StaticFields);
    if (!validOffsetPtr(staticFields))
        return 0;

    uintptr_t inst = ReadMemorySafe<uintptr_t>(remoteCall, staticFields);
    if (!checkValidPointer64bits(inst))
        return 0;

    uintptr_t instKlass = ReadMemorySafe<uintptr_t>(remoteCall, inst);
    if (!checkValidPointer64bits(instKlass))
        return 0;
    if (expectedInstanceKlass != 0 && instKlass != expectedInstanceKlass)
        return 0;

    if (outStaticFields)
        *outStaticFields = staticFields;
    return inst;
}

static inline uintptr_t ReadSingletonFromTypeInfo(RemoteCall *remoteCall,
                                                  uint64_t base,
                                                  uint64_t typeInfoRva,
                                                  uintptr_t *outStaticFields,
                                                  uintptr_t *outClass) {
    if (!base || !remoteCall || !typeInfoRva)
        return 0;

    uintptr_t cls = ReadMemorySafe<uintptr_t>(remoteCall, base + typeInfoRva);
    if (!checkValidPointer64bits(cls))
        return 0;

    uintptr_t parent = ReadMemorySafe<uintptr_t>(
        remoteCall, cls + kIl2CppClass_Parent);
    uintptr_t inst = ReadSingletonFromClassCandidate(remoteCall, parent, cls,
                                                     outStaticFields);
    if (inst != 0) {
        if (outClass)
            *outClass = cls;
        return inst;
    }

    inst = ReadSingletonFromClassCandidate(remoteCall, cls, cls,
                                           outStaticFields);
    if (inst != 0 && outClass)
        *outClass = cls;
    return inst;
}

static inline uintptr_t ReadDirectStaticFieldFromTypeInfo(
    RemoteCall *remoteCall, uint64_t base, uint64_t typeInfoRva,
    uint64_t fieldOffset) {
    if (!base || !remoteCall || !typeInfoRva)
        return 0;

    uintptr_t cls = ReadMemorySafe<uintptr_t>(remoteCall, base + typeInfoRva);
    if (!checkValidPointer64bits(cls))
        return 0;

    uintptr_t staticFields = ReadMemorySafe<uintptr_t>(
        remoteCall, cls + kIl2CppClass_StaticFields);
    if (!checkValidPointer64bits(staticFields))
        return 0;

    uintptr_t val =
        ReadMemorySafe<uintptr_t>(remoteCall, staticFields + fieldOffset);
    return checkValidPointer64bits(val) ? val : 0;
}

static inline uintptr_t ReadSingletonInstanceWithExpected(
    RemoteCall *remoteCall, uint64_t base, uint64_t methodInfoRva,
    uintptr_t expectedInstanceKlass) {
    if (!base || !remoteCall)
        return 0;

    uintptr_t mi = ReadMemorySafe<uintptr_t>(remoteCall, base + methodInfoRva);
    if (!validOffsetPtr(mi))
        return 0;

    uintptr_t methodKlass =
        ReadMemorySafe<uintptr_t>(remoteCall, mi + kMethodInfo_Klass);
    if (!validOffsetPtr(methodKlass))
        return 0;

    uintptr_t inst = ReadSingletonFromClassCandidate(
        remoteCall, methodKlass, expectedInstanceKlass, nullptr);
    if (inst != 0)
        return inst;

    uintptr_t rgctx = ReadMemorySafe<uintptr_t>(
        remoteCall, methodKlass + kIl2CppClass_RgctxData);
    if (validOffsetPtr(rgctx)) {
        uintptr_t closed =
            ReadMemorySafe<uintptr_t>(remoteCall, rgctx + kRgctx_ClosedClass);
        inst = ReadSingletonFromClassCandidate(remoteCall, closed,
                                               expectedInstanceKlass, nullptr);
        if (inst != 0)
            return inst;
    }

    uintptr_t parent = ReadMemorySafe<uintptr_t>(
        remoteCall, methodKlass + kIl2CppClass_Parent);
    return ReadSingletonFromClassCandidate(remoteCall, parent,
                                           expectedInstanceKlass, nullptr);
}

static inline uintptr_t ReadSingletonInstance(RemoteCall *remoteCall,
                                              uint64_t base,
                                              uint64_t methodInfoRva) {
    return ReadSingletonInstanceWithExpected(remoteCall, base, methodInfoRva, 0);
}

static inline uintptr_t ReadSingletonInstanceWithFallback(
    RemoteCall *remoteCall, uint64_t base, uint64_t primaryRva,
    uint64_t fallbackRva) {
    uintptr_t inst = ReadSingletonInstance(remoteCall, base, primaryRva);
    if (validOffsetPtr(inst))
        return inst;
    if (fallbackRva != 0 && fallbackRva != primaryRva) {
        return ReadSingletonInstance(remoteCall, base, fallbackRva);
    }
    return 0;
}

static inline uintptr_t Singleton_CBattleSystem(RemoteCall *remoteCall,
                                                uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base, kCBattleSystem,
                                             kCBattleSystem_Fallback);
}

static inline uintptr_t Singleton_BattleLogic(RemoteCall *remoteCall,
                                              uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base, kBattleLogic,
                                             kBattleLogic_Fallback);
}

static inline uintptr_t
Singleton_CHeroSelectNormalSystem(RemoteCall *remoteCall, uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base,
                                             kCHeroSelectNormalSystem,
                                             kCHeroSelectNormalSystem_Fallback);
}

static inline uintptr_t Singleton_CHeroSelectBaseSystem(RemoteCall *remoteCall,
                                                        uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base,
                                             kCHeroSelectBaseSystem,
                                             kCHeroSelectBaseSystem_Fallback);
}

static inline uintptr_t Singleton_CRoleInfoManager(RemoteCall *remoteCall,
                                                   uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base,
                                             kCRoleInfoManager,
                                             kCRoleInfoManager_Fallback);
}

static inline uintptr_t Singleton_CLadderSystem(RemoteCall *remoteCall,
                                                uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base, kCLadderSystem,
                                             kCLadderSystem_Fallback);
}

static inline uintptr_t MonoSingleton_CameraSystem(RemoteCall *remoteCall,
                                                   uint64_t base) {
    uintptr_t expectedCls = ReadMemorySafe<uintptr_t>(
        remoteCall, base + kCameraSystem_TypeInfo);
    if (!validOffsetPtr(expectedCls) ||
        !validOffsetPtr(ReadMemorySafe<uintptr_t>(remoteCall, expectedCls))) {
        expectedCls = 0;
    }

    uintptr_t inst = ReadSingletonFromTypeInfo(
        remoteCall, base, kCameraSystem_TypeInfo, nullptr, nullptr);
    if (checkValidPointer64bits(inst))
        return inst;

    static const uint64_t kCameraMethodRvas[] = {
        kCameraSystem_HasInstance,
        kCameraSystem,
        kCameraSystem_Fallback,
        kCameraSystem_OnEnterView_MI,
        kCameraSystem_OnCameraHeightChanged_MI,
        kCameraSystem_Ctor,
        kCameraSystem_DestroyInstance,
    };
    for (uint64_t rva : kCameraMethodRvas) {
        inst = ReadSingletonInstanceWithExpected(remoteCall, base, rva,
                                                 expectedCls);
        if (checkValidPointer64bits(inst))
            return inst;
    }
    return 0;
}

static inline uintptr_t ReadMobaCurrentCamera(RemoteCall *remoteCall,
                                              uint64_t base) {
    uintptr_t cam = ReadDirectStaticFieldFromTypeInfo(
        remoteCall, base, kMobaCamera_TypeInfo,
        kMobaCamera_StaticCurrentCamera);
    if (!checkValidPointer64bits(cam))
        return 0;
    uintptr_t nativePtr =
        ReadMemorySafe<uintptr_t>(remoteCall, cam + kUnityObject_CachedPtr);
    return checkValidPointer64bits(nativePtr) ? cam : 0;
}

static inline uintptr_t MonoSingleton_GameFramework(RemoteCall *remoteCall,
                                                    uint64_t base) {
    return ReadSingletonInstanceWithFallback(remoteCall, base, kGameFramework,
                                             kGameFramework_Fallback);
}

static inline uintptr_t Singleton_LLogicCore(RemoteCall *remoteCall,
                                             uint64_t base) {
    static const uint64_t kLogicRvas[] = {
        kLLogicCore,
        kLLogicCore_HasInstance,
        kLLogicCore_Fallback,
    };
    for (uint64_t rva : kLogicRvas) {
        uintptr_t inst = ReadSingletonInstance(remoteCall, base, rva);
        if (validOffsetPtr(inst))
            return inst;
    }
    return 0;
}

static inline uintptr_t MonoSingleton_KyriosFramework(RemoteCall *remoteCall,
                                                      uint64_t base) {
    uintptr_t expectedCls = ReadMemorySafe<uintptr_t>(
        remoteCall, base + kKyriosFramework_TypeInfo);
    if (!validOffsetPtr(expectedCls) ||
        !validOffsetPtr(ReadMemorySafe<uintptr_t>(remoteCall, expectedCls))) {
        expectedCls = 0;
    }

    uintptr_t inst = ReadSingletonFromTypeInfo(
        remoteCall, base, kKyriosFramework_TypeInfo, nullptr, nullptr);
    if (checkValidPointer64bits(inst))
        return inst;

    static const uint64_t kKyriosRvas[] = {
        kAdrKyriosFramework,
        kAdrKyriosFramework_HasInstance,
        kAdrKyriosFramework_Fallback,
        kAdrKyriosFramework_Ctor,
        kAdrKyriosFramework_OnDestroy,
    };
    if (expectedCls != 0) {
        for (uint64_t rva : kKyriosRvas) {
            inst = ReadSingletonInstanceWithExpected(
                remoteCall, base, rva, expectedCls);
            if (checkValidPointer64bits(inst))
                return inst;
        }
    }
    for (uint64_t rva : kKyriosRvas) {
        inst = ReadSingletonInstanceWithExpected(remoteCall, base, rva, 0);
        if (checkValidPointer64bits(inst))
            return inst;
    }
    return 0;
}

static inline int ReadRemoteListCount(RemoteCall *remoteCall, uintptr_t list) {
    if (!validOffsetPtr(list))
        return 0;
    int count = ReadMemorySafe<int>(remoteCall, list + kList_Size);

    return count >= 0 && count <= 256 ? count : 0;
}

static inline uintptr_t ReadRemoteListObject(RemoteCall *remoteCall,
                                             uintptr_t list, int index) {
    int count = ReadRemoteListCount(remoteCall, list);
    if (index < 0 || index >= count)
        return 0;

    uintptr_t items = ReadMemorySafe<uintptr_t>(remoteCall, list + kList_Items);
    if (!validOffsetPtr(items))
        return 0;

    uintptr_t length =
        ReadMemorySafe<uintptr_t>(remoteCall, items + kArray_Length);
    if ((uintptr_t)index >= length)
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall,
                                     items + kArray_Items +
                                         (uintptr_t)index * sizeof(uintptr_t));
}

static inline int ReadRemoteArrayCount(RemoteCall *remoteCall,
                                       uintptr_t array) {
    if (!validOffsetPtr(array))
        return 0;

    uintptr_t length =
        ReadMemorySafe<uintptr_t>(remoteCall, array + kArray_Length);
    return length <= 256 ? (int)length : 0;
}

static inline uintptr_t FindHorizonCampMarkerForCamp(RemoteCall *remoteCall,
                                                     uintptr_t horizonMarker,
                                                     int camp) {
    if (!validOffsetPtr(horizonMarker))
        return 0;

    uintptr_t markers = ReadMemorySafe<uintptr_t>(
        remoteCall, horizonMarker + kHorizonMarker_CampMarkers);
    int markerCount = ReadRemoteArrayCount(remoteCall, markers);
    for (int index = 0; index < markerCount; ++index) {
        uintptr_t marker = ReadMemorySafe<uintptr_t>(
            remoteCall,
            markers + kArray_Items + (uintptr_t)index * sizeof(uintptr_t));
        if (validOffsetPtr(marker) &&
            ReadMemorySafe<int>(remoteCall, marker + kHorizonCampMarker_Camp) ==
                camp) {
            return marker;
        }
    }

    return 0;
}

static inline uintptr_t ReadRemotePoolHandleObject(RemoteCall *remoteCall,
                                                   uintptr_t list, int index) {
    int count = ReadRemoteListCount(remoteCall, list);
    if (index < 0 || index >= count)
        return 0;

    uintptr_t items = ReadMemorySafe<uintptr_t>(remoteCall, list + kList_Items);
    if (!validOffsetPtr(items))
        return 0;

    uintptr_t length =
        ReadMemorySafe<uintptr_t>(remoteCall, items + kArray_Length);
    if ((uintptr_t)index >= length)
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall, items + kArray_Items +
                                                     (uintptr_t)index *
                                                         kPoolObjHandle_Size +
                                                     kPoolObjHandle_Object);
}

static inline uintptr_t GetActorManager(RemoteCall *remoteCall, uint64_t base) {
    uintptr_t framework = MonoSingleton_KyriosFramework(remoteCall, base);
    if (!validOffsetPtr(framework))
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall,
                                     framework + kKyriosFramework_ActorManager);
}

static inline uintptr_t GetHostLogic(RemoteCall *remoteCall, uint64_t base) {
    uintptr_t framework = MonoSingleton_KyriosFramework(remoteCall, base);
    if (!validOffsetPtr(framework))
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall,
                                     framework + kKyriosFramework_HostLogic);
}

static inline uintptr_t GetHostPlayer(RemoteCall *remoteCall, uint64_t base) {
    uintptr_t hostLogic = GetHostLogic(remoteCall, base);
    if (!validOffsetPtr(hostLogic))
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall,
                                     hostLogic + kVHostLogic_HostPlayer);
}

static inline int GetHostCamp(RemoteCall *remoteCall, uint64_t base) {
    uintptr_t hostPlayer = GetHostPlayer(remoteCall, base);

    return validOffsetPtr(hostPlayer)
               ? ReadMemorySafe<int>(remoteCall,
                                     hostPlayer + kPlayer_PlayerCamp)
               : 0;
}

static inline uintptr_t GetHostCaptain(RemoteCall *remoteCall, uint64_t base) {
    uintptr_t hostPlayer = GetHostPlayer(remoteCall, base);
    if (!validOffsetPtr(hostPlayer))
        return 0;

    return ReadMemorySafe<uintptr_t>(
        remoteCall, hostPlayer + kPlayer_CaptainLinker + kPoolObjHandle_Object);
}

static inline int ReadCrypticInt32(RemoteCall *remoteCall, uintptr_t address) {
    int key = ReadMemorySafe<int>(remoteCall, address);
    int value = ReadMemorySafe<int>(remoteCall, address + sizeof(int));

    return key ^ value;
}

static inline uintptr_t ReadGameActorManagerFromDesk(RemoteCall *remoteCall,
                                                     uintptr_t desk) {
    if (!validOffsetPtr(desk))
        return 0;

    uintptr_t battleLogic = ReadMemorySafe<uintptr_t>(
        remoteCall, desk + kLDeskBase_DeskBattleLogic);
    if (!validOffsetPtr(battleLogic))
        return 0;

    return ReadMemorySafe<uintptr_t>(remoteCall,
                                     battleLogic + kLBattleLogic_GameActorMgr);
}

static inline bool ReadBattleSystemIsInBattle(RemoteCall *remoteCall,
                                              uint64_t base) {
    uintptr_t battleSystem = Singleton_CBattleSystem(remoteCall, base);
    if (!validOffsetPtr(battleSystem))
        return false;

    return ReadMemorySafe<uint8_t>(
               remoteCall, battleSystem + kCBattleSystem_IsInBattle) == 1;
}

static inline bool IsBattleActive(RemoteCall *remoteCall, uint64_t base) {
    return ReadBattleSystemIsInBattle(remoteCall, base);
}

static inline uintptr_t GetLGameActorManager(RemoteCall *remoteCall,
                                             uint64_t base) {
    uintptr_t logicCore = Singleton_LLogicCore(remoteCall, base);
    if (!validOffsetPtr(logicCore))
        return 0;

    uintptr_t manager = ReadGameActorManagerFromDesk(
        remoteCall, ReadMemorySafe<uintptr_t>(
                        remoteCall, logicCore + kLLogicCore_CurUpdatingDesk));
    if (validOffsetPtr(manager))
        return manager;

    uintptr_t listView = ReadMemorySafe<uintptr_t>(
        remoteCall, logicCore + kLLogicCore_Instances);
    if (!validOffsetPtr(listView))
        return 0;

    uintptr_t context =
        ReadMemorySafe<uintptr_t>(remoteCall, listView + kListView_Context);
    int count = ReadRemoteListCount(remoteCall, context);
    for (int i = 0; i < count; ++i) {
        manager = ReadGameActorManagerFromDesk(
            remoteCall, ReadRemoteListObject(remoteCall, context, i));
        if (validOffsetPtr(manager))
            return manager;
    }

    return 0;
}

// MARK: - Resolve calculate vector/matrix

static void MultiplyMatrix4x4(const float *a, const float *b, float *out) {
    for (int column = 0; column < 4; ++column) {
        for (int row = 0; row < 4; ++row) {
            out[column * 4 + row] = a[row] * b[column * 4] +
                                    a[4 + row] * b[column * 4 + 1] +
                                    a[8 + row] * b[column * 4 + 2] +
                                    a[12 + row] * b[column * 4 + 3];
        }
    }
}

static bool ReadValidMatrix(RemoteCall *remoteCall, uintptr_t address,
                            float *out) {
    if (!validOffsetPtr(address) || !out)
        return false;
    if (![remoteCall remoteRead:address to:out size:sizeof(float) * 16])
        return false;

    float magnitude = 0.0f;
    for (int i = 0; i < 16; ++i) {
        if (!std::isfinite(out[i]))
            return false;
        magnitude += fabsf(out[i]);
    }

    return magnitude > 0.5f && magnitude < 1.0e8f;
}

static bool LooksLikeViewProjection(const float *matrix) {
    return fabsf(matrix[11]) > 0.01f || fabsf(matrix[15]) < 0.95f;
}

static uint64_t gDiscoveredNativeViewOff = UINT64_MAX;
static uint64_t gDiscoveredNativeProjOff = UINT64_MAX;
static uint64_t gDiscoveredNativeClipOff = UINT64_MAX;

static inline bool LooksLikeRigidViewMatrix(const float *m) {
    for (int i = 0; i < 16; ++i) {
        if (!std::isfinite(m[i]) || fabsf(m[i]) > 1.0e6f)
            return false;
    }
    if (fabsf(m[3]) > 1.0e-3f || fabsf(m[7]) > 1.0e-3f ||
        fabsf(m[11]) > 1.0e-3f || fabsf(m[15] - 1.0f) > 1.0e-2f) {
        return false;
    }
    float c0 = m[0] * m[0] + m[1] * m[1] + m[2] * m[2];
    float c1 = m[4] * m[4] + m[5] * m[5] + m[6] * m[6];
    float c2 = m[8] * m[8] + m[9] * m[9] + m[10] * m[10];
    if (c0 < 0.85f || c0 > 1.15f || c1 < 0.85f || c1 > 1.15f ||
        c2 < 0.85f || c2 > 1.15f) {
        return false;
    }
    float d01 = fabsf(m[0] * m[4] + m[1] * m[5] + m[2] * m[6]);
    float d02 = fabsf(m[0] * m[8] + m[1] * m[9] + m[2] * m[10]);
    float d12 = fabsf(m[4] * m[8] + m[5] * m[9] + m[6] * m[10]);
    return d01 < 0.05f && d02 < 0.05f && d12 < 0.05f;
}

static inline bool LooksLikePerspectiveProjMatrix(const float *m) {
    for (int i = 0; i < 16; ++i) {
        if (!std::isfinite(m[i]) || fabsf(m[i]) > 1.0e6f)
            return false;
    }
    if (fabsf(m[0]) < 0.1f || fabsf(m[0]) > 20.0f || fabsf(m[5]) < 0.1f ||
        fabsf(m[5]) > 20.0f) {
        return false;
    }
    if (fabsf(m[11] + 1.0f) > 0.02f && fabsf(m[11] - 1.0f) > 0.02f)
        return false;
    return fabsf(m[1]) < 1.0e-4f && fabsf(m[2]) < 1.0e-4f &&
           fabsf(m[3]) < 1.0e-4f && fabsf(m[4]) < 1.0e-4f &&
           fabsf(m[6]) < 1.0e-4f && fabsf(m[7]) < 1.0e-4f &&
           fabsf(m[8]) < 1.0e-2f && fabsf(m[9]) < 1.0e-2f &&
           fabsf(m[12]) < 1.0e-4f && fabsf(m[13]) < 1.0e-4f &&
           fabsf(m[15]) < 1.0e-4f;
}

static bool ReadCameraVPMatrix(RemoteCall *remoteCall, uintptr_t camera,
                               float *out) {
    if (!validOffsetPtr(camera))
        return false;

    uintptr_t nativeCamera =
        ReadMemorySafe<uintptr_t>(remoteCall, camera + kUnityObject_CachedPtr);
    if (!validOffsetPtr(nativeCamera))
        return false;

    uint64_t viewOff = (gDiscoveredNativeViewOff != UINT64_MAX)
                           ? gDiscoveredNativeViewOff
                           : kNativeCamera_WorldToCamera;
    uint64_t projOff = (gDiscoveredNativeProjOff != UINT64_MAX)
                           ? gDiscoveredNativeProjOff
                           : kNativeCamera_Projection;
    uint64_t clipOff = (gDiscoveredNativeClipOff != UINT64_MAX)
                           ? gDiscoveredNativeClipOff
                           : kNativeCamera_WorldToClip;

    float view[16] = {};
    float projection[16] = {};
    float viewProjection[16] = {};
    if (ReadValidMatrix(remoteCall, nativeCamera + viewOff, view) &&
        ReadValidMatrix(remoteCall, nativeCamera + projOff, projection)) {
        MultiplyMatrix4x4(projection, view, viewProjection);
        if (LooksLikeViewProjection(viewProjection)) {
            memcpy(out, viewProjection, sizeof(viewProjection));
            return true;
        }
    }

    if (clipOff != UINT64_MAX &&
        ReadValidMatrix(remoteCall, nativeCamera + clipOff, viewProjection) &&
        LooksLikeViewProjection(viewProjection)) {
        memcpy(out, viewProjection, sizeof(viewProjection));
        return true;
    }

    // Dynamic fallback for custom / newer Unity native Camera layouts:
    // read [0x40..0x2C0] once and locate orthonormal View + perspective Proj.
    enum { kScanStart = 0x40, kScanBytes = 0x280 };
    uint8_t buf[kScanBytes] = {};
    if (![remoteCall remoteRead:(nativeCamera + kScanStart)
                             to:buf
                           size:kScanBytes]) {
        return false;
    }

    uint64_t foundView = UINT64_MAX;
    uint64_t foundProj = UINT64_MAX;
    for (size_t off = 0; off + 64 <= kScanBytes; off += 4) {
        const float *m = (const float *)(buf + off);
        if (foundView == UINT64_MAX && LooksLikeRigidViewMatrix(m)) {
            foundView = kScanStart + off;
            memcpy(view, m, sizeof(view));
        } else if (foundProj == UINT64_MAX && LooksLikePerspectiveProjMatrix(m)) {
            foundProj = kScanStart + off;
            memcpy(projection, m, sizeof(projection));
        }
        if (foundView != UINT64_MAX && foundProj != UINT64_MAX)
            break;
    }

    if (foundView != UINT64_MAX && foundProj != UINT64_MAX) {
        MultiplyMatrix4x4(projection, view, viewProjection);
        if (LooksLikeViewProjection(viewProjection)) {
            gDiscoveredNativeViewOff = foundView;
            gDiscoveredNativeProjOff = foundProj;
            if (foundProj + 0x40 <= kScanStart + kScanBytes) {
                gDiscoveredNativeClipOff = foundProj + 0x40;
            }
            memcpy(out, viewProjection, sizeof(viewProjection));
            return true;
        }
    }

    return false;
}

static bool BuildMobaVPMatrix(RemoteCall *remoteCall, uintptr_t cameraSystem,
                              uint64_t unityBase, float *out) {
    if (!remoteCall || !out)
        return false;

    if (validOffsetPtr(cameraSystem)) {
        uintptr_t mobaCamera = ReadMemorySafe<uintptr_t>(
            remoteCall, cameraSystem + kCameraSystem_MobaCamera);
        uintptr_t requirements =
            validOffsetPtr(mobaCamera)
                ? ReadMemorySafe<uintptr_t>(
                      remoteCall, mobaCamera + kMobaCamera_Requirements)
                : 0;
        uintptr_t camera =
            validOffsetPtr(requirements)
                ? ReadMemorySafe<uintptr_t>(
                      remoteCall, requirements + kMobaRequirement_Camera)
                : 0;
        if (ReadCameraVPMatrix(remoteCall, camera, out))
            return true;

        camera = ReadMemorySafe<uintptr_t>(
            remoteCall, cameraSystem + kCameraSystem_MainCamera);
        if (ReadCameraVPMatrix(remoteCall, camera, out))
            return true;
    }

    if (unityBase != 0) {
        uintptr_t staticCam = ReadMobaCurrentCamera(remoteCall, unityBase);
        if (ReadCameraVPMatrix(remoteCall, staticCam, out))
            return true;
    }

    return false;
}

static bool BuildMobaVPMatrix(RemoteCall *remoteCall, uintptr_t cameraSystem,
                              float *out) {
    return BuildMobaVPMatrix(remoteCall, cameraSystem, 0, out);
}

static double DecimalScale(int value) {
    uint64_t magnitude =
        value < 0 ? (uint64_t)(-(int64_t)value) : (uint64_t)value;
    double scale = 1.0;
    while (magnitude != 0) {
        magnitude /= 10;
        scale *= 10.0;
    }

    return scale;
}

static Vector3 FixedPosition(VInt3 location, VInt3 forward) {
    double xScale = DecimalScale(forward.X);
    double yScale = DecimalScale(forward.Y);
    double zScale = DecimalScale(forward.Z);

    return Vector3(
        (float)(((double)location.X * xScale + forward.X) / (1000.0 * xScale)),
        (float)(((double)location.Y * yScale + forward.Y) / (1000.0 * yScale)),
        (float)(((double)location.Z * zScale + forward.Z) / (1000.0 * zScale)));
}

static Vector3 ReadActorPosition(RemoteCall *remoteCall, uintptr_t actor,
                                 uintptr_t logicActor) {
    VInt3 location =
        ReadMemorySafe<VInt3>(remoteCall, actor + kActorLinker_Location);
    VInt3 forward =
        ReadMemorySafe<VInt3>(remoteCall, actor + kActorLinker_Forward);
    Vector3 position = FixedPosition(location, forward);

    if (validOffsetPtr(logicActor)) {
        VInt3 logicLocation = ReadMemorySafe<VInt3>(
            remoteCall, logicActor + kLActorRoot_Location);
        VInt3 logicForward =
            ReadMemorySafe<VInt3>(remoteCall, logicActor + kLActorRoot_Forward);
        Vector3 logicPosition = FixedPosition(logicLocation, logicForward);
        if (fabsf(logicPosition.x) > 0.001f || fabsf(logicPosition.z) > 0.001f)
            position = logicPosition;
    }

    return position;
}

static Vector3 WorldToViewportPoint(Vector3 world, const float *matrix) {
    float x = matrix[0] * world.x + matrix[4] * world.y + matrix[8] * world.z +
              matrix[12];
    float y = matrix[1] * world.x + matrix[5] * world.y + matrix[9] * world.z +
              matrix[13];
    float w = matrix[3] * world.x + matrix[7] * world.y + matrix[11] * world.z +
              matrix[15];
    if (fabsf(w) < 1.0e-6f)
        return Vector3(0.0f, 0.0f, w);

    return Vector3(x / w * 0.5f + 0.5f, y / w * 0.5f + 0.5f, w);
}

static BOOL ProjectToOverlayPoint(Vector3 world, const float *viewProjection,
                                  CGFloat screenWidth, CGFloat screenHeight,
                                  CGFloat *outX, CGFloat *outY) {
    Vector3 viewport = WorldToViewportPoint(world, viewProjection);
    if (!std::isfinite(viewport.x) || !std::isfinite(viewport.y) ||
        !std::isfinite(viewport.z)) {
        return NO;
    }

    CGFloat x = 0.0;
    CGFloat y = 0.0;
    if (viewport.z > 0.0f) {
        x = viewport.x * screenWidth;
        y = (1.0f - viewport.y) * screenHeight;
    } else {
        x = (1.0f - viewport.x) * screenWidth;
        y = viewport.y * screenHeight;
    }

    if (!std::isfinite((double)x) || !std::isfinite((double)y)) {
        return NO;
    }

    if (outX)
        *outX = x;
    if (outY)
        *outY = y;

    return YES;
}

static BOOL IsScreenPointInside(CGFloat x, CGFloat y, CGFloat screenWidth,
                                CGFloat screenHeight) {
    return x >= 0.0f && y >= 0.0f && x <= screenWidth && y <= screenHeight;
}
