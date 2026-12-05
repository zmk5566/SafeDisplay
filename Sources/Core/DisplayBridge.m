#import "DisplayBridge.h"
#import <IOKit/IOKitLib.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

// --- Private SkyLight / CoreDisplay / IOKit IOAV function typedefs ---

typedef struct {
    uint32_t modeNumber;
    uint32_t flags;
    uint32_t width;
    uint32_t height;
    uint32_t depth;
    uint8_t  unknown[170];
    uint16_t freq;
    uint8_t  more_unknown[16];
    float    density;
} HC_SLSDisplayModeDescription;

// We also parse exact u32 offsets verified on Apple Silicon macOS:
// [0]=modeNumber, [1]=flags, [2]=width, [3]=height, [4]=depth, [5]=rowBytes,
// [6]=bitsPerPixel, [7]=bitsPerSample, [8]=samplesPerPixel, [9]=refreshRate

typedef void (*fn_SLSGetCurrentDisplayMode)(CGDirectDisplayID display, int32_t *modeNum);
typedef void (*fn_SLSGetNumberOfDisplayModes)(CGDirectDisplayID display, int32_t *nModes);
typedef void (*fn_SLSGetDisplayModeDescriptionOfLength)(CGDirectDisplayID display, int32_t idx, void *desc, int32_t length);
typedef CGError (*fn_SLSBeginDisplayConfiguration)(CGDisplayConfigRef *config);
typedef CGError (*fn_SLSConfigureDisplayMode)(CGDisplayConfigRef config, CGDirectDisplayID display, int32_t modeNum);
typedef CGError (*fn_SLSCompleteDisplayConfiguration)(CGDisplayConfigRef config, CGConfigureOption option);
typedef CGError (*fn_SLSCancelDisplayConfiguration)(CGDisplayConfigRef config);

typedef CFDictionaryRef (*fn_CoreDisplay_DisplayCreateInfoDictionary)(CGDirectDisplayID display);
typedef bool (*fn_CoreDisplay_Display_SupportsHDRMode)(CGDirectDisplayID display);
typedef bool (*fn_CoreDisplay_Display_IsHDRModeEnabled)(CGDirectDisplayID display);
typedef void (*fn_CoreDisplay_Display_SetHDRModeEnabled)(CGDirectDisplayID display, bool enabled);

typedef CFTypeRef (*fn_IOAVServiceCreateWithService)(CFAllocatorRef allocator, io_service_t service);
typedef CFDataRef (*fn_IOAVServiceCopyEDID)(CFTypeRef service);
typedef IOReturn  (*fn_IOAVServiceSetVirtualEDIDMode)(CFTypeRef service, uint32_t mode, CFDataRef _Nullable edidData);
typedef CFTypeRef (*fn_IOAVControllerCreateWithService)(CFAllocatorRef allocator, io_service_t service);
typedef IOReturn  (*fn_IOAVControllerForceHotPlugDetect)(CFTypeRef controller);

static void *gSkyLight = NULL;
static void *gCoreDisplay = NULL;
static void *gIOKit = NULL;

static fn_SLSGetCurrentDisplayMode pSLSGetCurrentDisplayMode = NULL;
static fn_SLSGetNumberOfDisplayModes pSLSGetNumberOfDisplayModes = NULL;
static fn_SLSGetDisplayModeDescriptionOfLength pSLSGetDisplayModeDescriptionOfLength = NULL;
static fn_SLSBeginDisplayConfiguration pSLSBeginDisplayConfiguration = NULL;
static fn_SLSConfigureDisplayMode pSLSConfigureDisplayMode = NULL;
static fn_SLSCompleteDisplayConfiguration pSLSCompleteDisplayConfiguration = NULL;
static fn_SLSCancelDisplayConfiguration pSLSCancelDisplayConfiguration = NULL;

static fn_CoreDisplay_DisplayCreateInfoDictionary pCDCreateInfoDict = NULL;
static fn_CoreDisplay_Display_SupportsHDRMode pCDSupportsHDR = NULL;
static fn_CoreDisplay_Display_IsHDRModeEnabled pCDIsHDREnabled = NULL;
static fn_CoreDisplay_Display_SetHDRModeEnabled pCDSetHDREnabled = NULL;

static fn_IOAVServiceCreateWithService pIOAVServiceCreateWithService = NULL;
static fn_IOAVServiceCopyEDID pIOAVServiceCopyEDID = NULL;
static fn_IOAVServiceSetVirtualEDIDMode pIOAVServiceSetVirtualEDIDMode = NULL;
static fn_IOAVControllerCreateWithService pIOAVControllerCreateWithService = NULL;
static fn_IOAVControllerForceHotPlugDetect pIOAVControllerForceHotPlugDetect = NULL;

static void ensureSymbolsLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gSkyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (gSkyLight) {
            pSLSGetCurrentDisplayMode = dlsym(gSkyLight, "SLSGetCurrentDisplayMode");
            pSLSGetNumberOfDisplayModes = dlsym(gSkyLight, "SLSGetNumberOfDisplayModes");
            pSLSGetDisplayModeDescriptionOfLength = dlsym(gSkyLight, "SLSGetDisplayModeDescriptionOfLength");
            pSLSBeginDisplayConfiguration = dlsym(gSkyLight, "SLSBeginDisplayConfiguration");
            pSLSConfigureDisplayMode = dlsym(gSkyLight, "SLSConfigureDisplayMode");
            pSLSCompleteDisplayConfiguration = dlsym(gSkyLight, "SLSCompleteDisplayConfiguration");
            pSLSCancelDisplayConfiguration = dlsym(gSkyLight, "SLSCancelDisplayConfiguration");
        }
        gCoreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY);
        if (gCoreDisplay) {
            pCDCreateInfoDict = dlsym(gCoreDisplay, "CoreDisplay_DisplayCreateInfoDictionary");
            pCDSupportsHDR = dlsym(gCoreDisplay, "CoreDisplay_Display_SupportsHDRMode");
            pCDIsHDREnabled = dlsym(gCoreDisplay, "CoreDisplay_Display_IsHDRModeEnabled");
            pCDSetHDREnabled = dlsym(gCoreDisplay, "CoreDisplay_Display_SetHDRModeEnabled");
        }
        gIOKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (gIOKit) {
            pIOAVServiceCreateWithService = dlsym(gIOKit, "IOAVServiceCreateWithService");
            pIOAVServiceCopyEDID = dlsym(gIOKit, "IOAVServiceCopyEDID");
            pIOAVServiceSetVirtualEDIDMode = dlsym(gIOKit, "IOAVServiceSetVirtualEDIDMode");
            pIOAVControllerCreateWithService = dlsym(gIOKit, "IOAVControllerCreateWithService");
            pIOAVControllerForceHotPlugDetect = dlsym(gIOKit, "IOAVControllerForceHotPlugDetect");
        }
    });
}

// Helper: find CADisplay matching CGDirectDisplayID
static id _Nullable findCADisplay(CGDirectDisplayID displayID) {
    Class caDisplayClass = NSClassFromString(@"CADisplay");
    if (!caDisplayClass) return nil;
    SEL displaysSel = NSSelectorFromString(@"displays");
    if (![caDisplayClass respondsToSelector:displaysSel]) return nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    NSArray *displays = [caDisplayClass performSelector:displaysSel];
#pragma clang diagnostic pop
    for (id d in displays) {
        @try {
            NSNumber *did = [d valueForKey:@"displayId"];
            if (did && [did unsignedIntValue] == displayID) {
                return d;
            }
        } @catch (NSException *e) {
            continue;
        }
    }
    return nil;
}

static NSString *safeString(id _Nullable obj, NSString *fallback) {
    if ([obj isKindOfClass:[NSString class]] && [(NSString *)obj length] > 0) {
        return (NSString *)obj;
    }
    return fallback;
}

static NSString *uuidStringForDisplay(CGDirectDisplayID displayID) {
    CFUUIDRef uuidRef = CGDisplayCreateUUIDFromDisplayID(displayID);
    if (!uuidRef) return [NSString stringWithFormat:@"DISPLAY-%u", displayID];
    CFStringRef strRef = CFUUIDCreateString(kCFAllocatorDefault, uuidRef);
    CFRelease(uuidRef);
    if (!strRef) return [NSString stringWithFormat:@"DISPLAY-%u", displayID];
    NSString *res = (__bridge_transfer NSString *)strRef;
    return res;
}

static NSString *displayNameFromCoreDisplay(CGDirectDisplayID displayID, BOOL isBuiltin) {
    ensureSymbolsLoaded();
    if (pCDCreateInfoDict) {
        CFDictionaryRef dictRef = pCDCreateInfoDict(displayID);
        if (dictRef) {
            NSDictionary *dict = (__bridge_transfer NSDictionary *)dictRef;
            NSDictionary *names = dict[@"DisplayProductName"];
            if ([names isKindOfClass:[NSDictionary class]] && names.count > 0) {
                NSString *en = names[@"en_US"] ?: names[@"en"] ?: names.allValues.firstObject;
                if ([en isKindOfClass:[NSString class]] && en.length > 0) {
                    return en;
                }
            }
        }
    }
    id caDisp = findCADisplay(displayID);
    if (caDisp) {
        @try {
            NSString *pn = [caDisp valueForKey:@"productName"];
            if ([pn isKindOfClass:[NSString class]] && pn.length > 0) return pn;
            NSString *nm = [caDisp valueForKey:@"name"];
            if ([nm isKindOfClass:[NSString class]] && nm.length > 0) return nm;
        } @catch (NSException *e) {}
    }
    return isBuiltin ? @"Built-in Display" : [NSString stringWithFormat:@"External Display %u", displayID];
}

// Match IOMobileFramebufferShim io_service_t for a CGDirectDisplayID
// Returns retained io_service_t (caller must IOObjectRelease) or IO_OBJECT_NULL
static io_service_t findIOMFBServiceForDisplay(CGDirectDisplayID displayID) {
    BOOL isBuiltin = CGDisplayIsBuiltin(displayID);
    uint32_t targetVendor = CGDisplayVendorNumber(displayID);
    uint32_t targetModel = CGDisplayModelNumber(displayID);

    io_iterator_t iter = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iter);
    if (kr != KERN_SUCCESS || !iter) return IO_OBJECT_NULL;

    io_service_t fallbackExternal = IO_OBJECT_NULL;
    io_service_t matched = IO_OBJECT_NULL;
    io_service_t service = IO_OBJECT_NULL;

    while ((service = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
        io_string_t pathBuf;
        memset(pathBuf, 0, sizeof(pathBuf));
        IORegistryEntryGetPath(service, kIOServicePlane, pathBuf);
        NSString *path = [NSString stringWithUTF8String:pathBuf];
        BOOL pathIsExt = ([path rangeOfString:@"dispext" options:NSCaseInsensitiveSearch].location != NSNotFound);

        if (isBuiltin && !pathIsExt) {
            matched = service;
            break;
        }
        if (!isBuiltin && pathIsExt) {
            // Check if this external pipe has DisplayAttributes matching vendor/model or active TimingElements
            CFTypeRef attrsRef = IORegistryEntryCreateCFProperty(service, CFSTR("DisplayAttributes"), kCFAllocatorDefault, 0);
            BOOL hasAttrs = NO;
            BOOL exactMatch = NO;
            if (attrsRef && CFGetTypeID(attrsRef) == CFDictionaryGetTypeID()) {
                NSDictionary *attrs = (__bridge NSDictionary *)attrsRef;
                NSDictionary *prod = attrs[@"ProductAttributes"];
                if ([prod isKindOfClass:[NSDictionary class]]) {
                    hasAttrs = YES;
                    uint32_t legVendor = [prod[@"LegacyManufacturerID"] unsignedIntValue];
                    uint64_t prodID = [prod[@"ProductID"] unsignedLongLongValue];
                    if (legVendor == targetVendor && ((uint32_t)(prodID & 0xFFFF) == targetModel || targetModel == 0)) {
                        exactMatch = YES;
                    }
                }
            }
            if (attrsRef) CFRelease(attrsRef);

            if (exactMatch) {
                matched = service;
                break;
            }
            if (hasAttrs && fallbackExternal == IO_OBJECT_NULL) {
                fallbackExternal = service;
                continue; // keep retained
            }
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iter);

    if (matched != IO_OBJECT_NULL) {
        if (fallbackExternal != IO_OBJECT_NULL) IOObjectRelease(fallbackExternal);
        return matched;
    }
    return fallbackExternal;
}

// Find external DCPAVServiceProxy / IOAVService io_service_t
static io_service_t findExternalIOAVService(CGDirectDisplayID displayID, BOOL wantController) {
    if (CGDisplayIsBuiltin(displayID)) return IO_OBJECT_NULL;
    const char *clsNames[2] = {
        wantController ? "DCPAVControllerProxy" : "DCPAVServiceProxy",
        wantController ? "IOAVController" : "IOAVService"
    };
    for (int c = 0; c < 2; c++) {
        io_iterator_t iter = 0;
        kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(clsNames[c]), &iter);
        if (kr != KERN_SUCCESS || !iter) continue;

        io_service_t fallback = IO_OBJECT_NULL;
        io_service_t svc = IO_OBJECT_NULL;
        while ((svc = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
            io_string_t pathBuf;
            memset(pathBuf, 0, sizeof(pathBuf));
            IORegistryEntryGetPath(svc, kIOServicePlane, pathBuf);
            NSString *path = [NSString stringWithUTF8String:pathBuf];
            BOOL isExt = ([path rangeOfString:@"dcpext" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                         ([path rangeOfString:@"dispext" options:NSCaseInsensitiveSearch].location != NSNotFound);
            if (isExt) {
                if (fallback != IO_OBJECT_NULL) IOObjectRelease(fallback);
                IOObjectRelease(iter);
                return svc;
            }
            if (fallback == IO_OBJECT_NULL) {
                fallback = svc;
                continue;
            }
            IOObjectRelease(svc);
        }
        IOObjectRelease(iter);
        if (fallback != IO_OBJECT_NULL) return fallback;
    }
    return IO_OBJECT_NULL;
}

static NSString *pixelEncodingName(int val) {
    switch (val) {
        case 0: return @"RGB";
        case 1: return @"YCbCr 4:4:4";
        case 2: return @"YCbCr 4:2:2";
        case 3: return @"YCbCr 4:2:0";
        default: return [NSString stringWithFormat:@"Encoding(%d)", val];
    }
}

static NSString *dynamicRangeName(int val) {
    switch (val) {
        case 0: return @"Full";
        case 1: return @"Limited";
        default: return [NSString stringWithFormat:@"Range(%d)", val];
    }
}

static NSString *eotfName(int val) {
    switch (val) {
        case 0: return @"SDR";
        case 1: return @"HDR10 (PQ)";
        case 2: return @"HLG";
        case 3: return @"Dolby Vision";
        default: return [NSString stringWithFormat:@"EOTF(%d)", val];
    }
}

@implementation HCDisplayBridge

+ (NSArray<NSDictionary<NSString *, id> *> *)listDisplays {
    ensureSymbolsLoaded();
    CGDirectDisplayID ids[16];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(16, ids, &count) != kCGErrorSuccess) {
        return @[];
    }

    NSMutableArray *result = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) {
        CGDirectDisplayID did = ids[i];
        BOOL isBuiltin = CGDisplayIsBuiltin(did);
        BOOL isMain = CGDisplayIsMain(did);
        NSString *uuid = uuidStringForDisplay(did);
        NSString *name = displayNameFromCoreDisplay(did, isBuiltin);

        CGDisplayModeRef curCG = CGDisplayCopyDisplayMode(did);
        size_t logW = curCG ? CGDisplayModeGetWidth(curCG) : CGDisplayPixelsWide(did);
        size_t logH = curCG ? CGDisplayModeGetHeight(curCG) : CGDisplayPixelsHigh(did);
        size_t physW = curCG ? CGDisplayModeGetPixelWidth(curCG) : logW;
        size_t physH = curCG ? CGDisplayModeGetPixelHeight(curCG) : logH;
        double hz = curCG ? CGDisplayModeGetRefreshRate(curCG) : 0.0;
        int32_t curModeNum = curCG ? CGDisplayModeGetIODisplayModeID(curCG) : -1;
        if (curCG) CGDisplayModeRelease(curCG);

        uint32_t depth = 8;
        uint32_t bitsPerSample = 8;
        if (pSLSGetCurrentDisplayMode && pSLSGetDisplayModeDescriptionOfLength) {
            int32_t slsCur = 0;
            pSLSGetCurrentDisplayMode(did, &slsCur);
            curModeNum = slsCur;
            uint32_t desc[64];
            memset(desc, 0, sizeof(desc));
            pSLSGetDisplayModeDescriptionOfLength(did, slsCur, desc, 212);
            if (desc[4] > 0) depth = desc[4];
            if (desc[7] > 0) bitsPerSample = desc[7];
            if (hz <= 0.1 && desc[9] > 0) hz = (double)desc[9];
        }

        // CADisplay wire details
        NSString *wireDesc = @"";
        NSString *wireColorMode = @"auto";
        NSString *wireHdrMode = @"SDR";
        NSInteger wireBitDepth = (NSInteger)bitsPerSample;
        BOOL wireIsYCbCr = NO;
        BOOL wireIsVRR = NO;
        BOOL forceFRL = NO;
        NSString *transport = isBuiltin ? @"Internal" : @"External";
        NSInteger physModeCount = 0;

        id caDisp = findCADisplay(did);
        if (caDisp) {
            @try {
                id cm = [caDisp valueForKey:@"currentMode"];
                if (cm) {
                    wireDesc = [cm description] ?: @"";
                    wireColorMode = safeString([cm valueForKey:@"colorMode"], @"auto");
                    wireHdrMode = safeString([cm valueForKey:@"hdrMode"], @"SDR");
                    NSNumber *bd = [cm valueForKey:@"bitDepth"];
                    if (bd && [bd integerValue] > 0) wireBitDepth = [bd integerValue];
                    NSNumber *yc = [cm valueForKey:@"colorModeIsYCbCr"];
                    if (yc) wireIsYCbCr = [yc boolValue];
                    NSNumber *vrr = [cm valueForKey:@"isVRR"];
                    if (vrr) wireIsVRR = [vrr boolValue];
                    NSNumber *caHz = [cm valueForKey:@"refreshRate"];
                    if (hz <= 0.1 && caHz && [caHz doubleValue] > 0.1) hz = [caHz doubleValue];
                }
                NSArray *avail = [caDisp valueForKey:@"availableModes"];
                if ([avail isKindOfClass:[NSArray class]]) physModeCount = avail.count;
                NSNumber *frl = [caDisp valueForKey:@"forceFixedRateLinksEnabled"];
                if (frl) forceFRL = [frl boolValue];
                NSString *tr = [caDisp valueForKey:@"transportType"];
                if ([tr isKindOfClass:[NSString class]] && tr.length > 0) transport = tr;
            } @catch (NSException *e) {}
        }

        NSDictionary *hdrInfo = [self getHDRStateForDisplay:did];
        NSDictionary *ditherInfo = [self getDitherStateForDisplay:did];

        [result addObject:@{
            @"displayID": @(did),
            @"uuid": uuid,
            @"name": name,
            @"isBuiltin": @(isBuiltin),
            @"isMain": @(isMain),
            @"vendor": @(CGDisplayVendorNumber(did)),
            @"model": @(CGDisplayModelNumber(did)),
            @"serial": @(CGDisplaySerialNumber(did)),
            @"logicalWidth": @(logW),
            @"logicalHeight": @(logH),
            @"pixelWidth": @(physW),
            @"pixelHeight": @(physH),
            @"scale": @(logW > 0 ? (int)((physW + logW / 2) / logW) : 1),
            @"refreshRate": @(hz),
            @"currentModeNumber": @(curModeNum),
            @"depth": @(depth),
            @"bitsPerSample": @(bitsPerSample),
            @"wireDescription": wireDesc,
            @"wireColorMode": wireColorMode,
            @"wireHdrMode": wireHdrMode,
            @"wireBitDepth": @(wireBitDepth),
            @"wireIsYCbCr": @(wireIsYCbCr),
            @"wireIsVRR": @(wireIsVRR),
            @"forceFRLEnabled": @(forceFRL),
            @"transport": transport,
            @"physicalModeCount": @(physModeCount),
            @"supportsHDR": hdrInfo[@"supported"] ?: @NO,
            @"hdrEnabled": hdrInfo[@"enabled"] ?: @NO,
            @"ditherSupported": ditherInfo[@"supported"] ?: @NO,
            @"ditherEnabled": ditherInfo[@"enabled"] ?: @YES,
        }];
    }
    return result;
}

+ (NSArray<NSDictionary<NSString *, id> *> *)listLogicalModesForDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    int32_t curModeNum = -1;
    if (pSLSGetCurrentDisplayMode) {
        pSLSGetCurrentDisplayMode(displayID, &curModeNum);
    }

    NSDictionary *opts = @{ (__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES };
    CFArrayRef modesRef = CGDisplayCopyAllDisplayModes(displayID, (__bridge CFDictionaryRef)opts);
    if (!modesRef) return @[];
    NSArray *cgModes = (__bridge_transfer NSArray *)modesRef;

    NSMutableArray *result = [NSMutableArray arrayWithCapacity:cgModes.count];
    for (id obj in cgModes) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
        int32_t modeNum = CGDisplayModeGetIODisplayModeID(m);
        size_t logW = CGDisplayModeGetWidth(m);
        size_t logH = CGDisplayModeGetHeight(m);
        size_t physW = CGDisplayModeGetPixelWidth(m);
        size_t physH = CGDisplayModeGetPixelHeight(m);
        double hz = CGDisplayModeGetRefreshRate(m);
        uint32_t ioFlags = CGDisplayModeGetIOFlags(m);

        uint32_t depth = 8;
        uint32_t bitsPerSample = 8;
        if (pSLSGetDisplayModeDescriptionOfLength && modeNum >= 0) {
            uint32_t desc[64];
            memset(desc, 0, sizeof(desc));
            pSLSGetDisplayModeDescriptionOfLength(displayID, modeNum, desc, 212);
            if (desc[4] > 0) depth = desc[4];
            if (desc[7] > 0) bitsPerSample = desc[7];
            if (hz <= 0.1 && desc[9] > 0) hz = (double)desc[9];
        }

        int scale = (logW > 0) ? (int)((physW + logW / 2) / logW) : 1;
        BOOL isDefault = (ioFlags & 0x00000004) != 0; // kDisplayModeDefaultFlag
        BOOL isSafe = (ioFlags & 0x00000002) != 0;    // kDisplayModeSafeFlag
        BOOL isNative = (ioFlags & 0x02000000) != 0;  // kDisplayModeNativeFlag

        [result addObject:@{
            @"modeNumber": @(modeNum),
            @"logicalWidth": @(logW),
            @"logicalHeight": @(logH),
            @"pixelWidth": @(physW),
            @"pixelHeight": @(physH),
            @"scale": @(scale),
            @"refreshRate": @(hz),
            @"depth": @(depth),
            @"bitsPerSample": @(bitsPerSample),
            @"isCurrent": @(modeNum == curModeNum),
            @"isDefault": @(isDefault),
            @"isSafe": @(isSafe),
            @"isNative": @(isNative),
        }];
    }
    return result;
}

+ (NSArray<NSDictionary<NSString *, id> *> *)listPhysicalModesForDisplay:(CGDirectDisplayID)displayID {
    id caDisp = findCADisplay(displayID);
    if (!caDisp) return @[];
    NSMutableArray *result = [NSMutableArray array];
    @try {
        id curMode = [caDisp valueForKey:@"currentMode"];
        NSString *curDesc = [curMode description] ?: @"";
        NSArray *modes = [caDisp valueForKey:@"availableModes"];
        if (![modes isKindOfClass:[NSArray class]]) return @[];

        for (NSUInteger i = 0; i < modes.count; i++) {
            id m = modes[i];
            NSString *desc = [m description] ?: @"";
            NSInteger w = [[m valueForKey:@"width"] integerValue];
            NSInteger h = [[m valueForKey:@"height"] integerValue];
            double hz = [[m valueForKey:@"refreshRate"] doubleValue];
            NSString *cm = safeString([m valueForKey:@"colorMode"], @"unknown");
            NSInteger bd = [[m valueForKey:@"bitDepth"] integerValue];
            BOOL isYCbCr = [[m valueForKey:@"colorModeIsYCbCr"] boolValue];
            NSString *hdr = safeString([m valueForKey:@"hdrMode"], @"SDR");
            NSString *gamut = safeString([m valueForKey:@"colorGamut"], @"");
            BOOL isVRR = [[m valueForKey:@"isVRR"] boolValue];
            BOOL highBW = [[m valueForKey:@"highBandwidth"] boolValue];
            BOOL isVirtual = [[m valueForKey:@"isVirtual"] boolValue];
            BOOL isCurrent = (curMode != nil) && ([m isEqual:curMode] || [desc isEqualToString:curDesc]);

            [result addObject:@{
                @"index": @(i),
                @"width": @(w),
                @"height": @(h),
                @"refreshRate": @(hz),
                @"colorMode": cm,
                @"bitDepth": @(bd),
                @"isYCbCr": @(isYCbCr),
                @"hdrMode": hdr,
                @"colorGamut": gamut,
                @"isVRR": @(isVRR),
                @"highBandwidth": @(highBW),
                @"isVirtual": @(isVirtual),
                @"description": desc,
                @"isCurrent": @(isCurrent),
            }];
        }
    } @catch (NSException *e) {}
    return result;
}

+ (NSArray<NSDictionary<NSString *, id> *> *)listIOMFBColorElementsForDisplay:(CGDirectDisplayID)displayID {
    io_service_t svc = findIOMFBServiceForDisplay(displayID);
    if (svc == IO_OBJECT_NULL) return @[];

    NSMutableArray *result = [NSMutableArray array];
    CFTypeRef ref = IORegistryEntryCreateCFProperty(svc, CFSTR("ColorElements"), kCFAllocatorDefault, 0);
    IOObjectRelease(svc);
    if (!ref) return @[];

    if (CFGetTypeID(ref) == CFArrayGetTypeID()) {
        NSArray *arr = (__bridge NSArray *)ref;
        for (NSDictionary *item in arr) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            int enc = [item[@"PixelEncoding"] intValue];
            int dr = [item[@"DynamicRange"] intValue];
            int eotf = [item[@"EOTF"] intValue];
            int depth = [item[@"Depth"] intValue];
            int dsc = [item[@"SupportsDSC"] intValue];
            int eid = [item[@"ID"] intValue];
            int score = [item[@"Score"] intValue];
            [result addObject:@{
                @"id": @(eid),
                @"depth": @(depth),
                @"pixelEncoding": pixelEncodingName(enc),
                @"dynamicRange": dynamicRangeName(dr),
                @"eotf": eotfName(eotf),
                @"supportsDSC": @(dsc != 0),
                @"score": @(score),
            }];
        }
    }
    CFRelease(ref);
    return result;
}

+ (NSDictionary<NSString *, id> *)setLogicalMode:(int32_t)modeNumber forDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    if (pSLSBeginDisplayConfiguration && pSLSConfigureDisplayMode && pSLSCompleteDisplayConfiguration) {
        CGDisplayConfigRef cfg = NULL;
        CGError err = pSLSBeginDisplayConfiguration(&cfg);
        if (err != kCGErrorSuccess || !cfg) {
            return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"SLSBeginDisplayConfiguration 失败 (err=%d)", err] };
        }
        err = pSLSConfigureDisplayMode(cfg, displayID, modeNumber);
        if (err != kCGErrorSuccess) {
            if (pSLSCancelDisplayConfiguration) pSLSCancelDisplayConfiguration(cfg);
            return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"SLSConfigureDisplayMode 失败 (err=%d)", err] };
        }
        err = pSLSCompleteDisplayConfiguration(cfg, kCGConfigurePermanently);
        if (err != kCGErrorSuccess) {
            return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"SLSCompleteDisplayConfiguration 失败 (err=%d)", err] };
        }
        return @{ @"ok": @YES, @"message": [NSString stringWithFormat:@"已切换逻辑显示模式 #%d", modeNumber] };
    }
    return @{ @"ok": @NO, @"message": @"SkyLight API 不可用" };
}

+ (NSDictionary<NSString *, id> *)setPhysicalModeAtIndex:(NSInteger)index forDisplay:(CGDirectDisplayID)displayID {
    id caDisp = findCADisplay(displayID);
    if (!caDisp) {
        return @{ @"ok": @NO, @"message": @"未找到对应的 CADisplay 实例" };
    }
    @try {
        NSArray *modes = [caDisp valueForKey:@"availableModes"];
        if (![modes isKindOfClass:[NSArray class]] || index < 0 || index >= (NSInteger)modes.count) {
            return @{ @"ok": @NO, @"message": @"目标物理模式索引越界" };
        }
        id targetMode = modes[index];
        SEL setSel = NSSelectorFromString(@"setCurrentMode:");
        if (![caDisp respondsToSelector:setSel]) {
            return @{ @"ok": @NO, @"message": @"CADisplay 不支持 setCurrentMode:" };
        }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [caDisp performSelector:setSel withObject:targetMode];
#pragma clang diagnostic pop
        return @{ @"ok": @YES, @"message": [NSString stringWithFormat:@"已请求底层物理模式: %@", [targetMode description]] };
    } @catch (NSException *e) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"切换物理模式异常: %@", e.reason ?: e.name] };
    }
}

+ (NSDictionary<NSString *, id> *)setPhysicalColorModeString:(NSString *)colorMode forDisplay:(CGDirectDisplayID)displayID {
    id caDisp = findCADisplay(displayID);
    if (!caDisp) {
        return @{ @"ok": @NO, @"message": @"未找到对应的 CADisplay 实例" };
    }
    @try {
        SEL setSel = NSSelectorFromString(@"setColorMode:");
        if (![caDisp respondsToSelector:setSel]) {
            return @{ @"ok": @NO, @"message": @"CADisplay 不支持 setColorMode:" };
        }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [caDisp performSelector:setSel withObject:colorMode];
#pragma clang diagnostic pop
        return @{ @"ok": @YES, @"message": [NSString stringWithFormat:@"已设置底层 ColorMode = %@", colorMode] };
    } @catch (NSException *e) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"设置 ColorMode 异常: %@", e.reason ?: e.name] };
    }
}

+ (NSDictionary<NSString *, id> *)getHDRStateForDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    BOOL supported = pCDSupportsHDR ? (BOOL)pCDSupportsHDR(displayID) : NO;
    BOOL enabled = (supported && pCDIsHDREnabled) ? (BOOL)pCDIsHDREnabled(displayID) : NO;
    return @{ @"supported": @(supported), @"enabled": @(enabled) };
}

+ (NSDictionary<NSString *, id> *)setHDREnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    if (!pCDSetHDREnabled) {
        return @{ @"ok": @NO, @"message": @"CoreDisplay HDR API 不可用" };
    }
    pCDSetHDREnabled(displayID, enabled ? true : false);
    return @{ @"ok": @YES, @"message": enabled ? @"已开启 HDR" : @"已关闭 HDR" };
}

+ (NSDictionary<NSString *, id> *)getDitherStateForDisplay:(CGDirectDisplayID)displayID {
    io_service_t svc = findIOMFBServiceForDisplay(displayID);
    if (svc == IO_OBJECT_NULL) {
        return @{ @"supported": @NO, @"enabled": @YES };
    }
    CFTypeRef ref = IORegistryEntryCreateCFProperty(svc, CFSTR("enableDither"), kCFAllocatorDefault, 0);
    IOObjectRelease(svc);
    if (!ref) {
        return @{ @"supported": @NO, @"enabled": @YES };
    }
    BOOL enabled = YES;
    if (CFGetTypeID(ref) == CFBooleanGetTypeID()) {
        enabled = CFBooleanGetValue((CFBooleanRef)ref) ? YES : NO;
    }
    CFRelease(ref);
    return @{ @"supported": @YES, @"enabled": @(enabled) };
}

+ (NSDictionary<NSString *, id> *)setDitherEnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID {
    io_service_t svc = findIOMFBServiceForDisplay(displayID);
    if (svc == IO_OBJECT_NULL) {
        return @{ @"ok": @NO, @"message": @"未找到该屏幕对应的 IOMobileFramebufferShim" };
    }
    kern_return_t kr = IORegistryEntrySetCFProperty(svc, CFSTR("enableDither"), enabled ? kCFBooleanTrue : kCFBooleanFalse);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"写入 enableDither 失败 (kr=0x%x)", kr] };
    }
    return @{ @"ok": @YES, @"message": enabled ? @"已开启 GPU 抖动" : @"已关闭 GPU 抖动 (Dithering Off)" };
}

+ (NSDictionary<NSString *, id> *)setForceFRLEnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID {
    id caDisp = findCADisplay(displayID);
    if (!caDisp) {
        return @{ @"ok": @NO, @"message": @"未找到对应的 CADisplay" };
    }
    @try {
        [caDisp setValue:@(enabled) forKey:@"forceFixedRateLinksEnabled"];
        return @{ @"ok": @YES, @"message": enabled ? @"已开启 Force FRL" : @"已关闭 Force FRL" };
    } @catch (NSException *e) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"设置 Force FRL 失败: %@", e.reason ?: e.name] };
    }
}

+ (nullable NSData *)readEDIDForDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    // 1. Try IOAVServiceCopyEDID on external display
    if (!CGDisplayIsBuiltin(displayID) && pIOAVServiceCreateWithService && pIOAVServiceCopyEDID) {
        io_service_t svc = findExternalIOAVService(displayID, NO);
        if (svc != IO_OBJECT_NULL) {
            CFTypeRef avSvc = pIOAVServiceCreateWithService(kCFAllocatorDefault, svc);
            IOObjectRelease(svc);
            if (avSvc) {
                CFDataRef edidRef = pIOAVServiceCopyEDID(avSvc);
                CFRelease(avSvc);
                if (edidRef) {
                    NSData *data = (__bridge_transfer NSData *)edidRef;
                    if (data.length >= 128) return data;
                }
            }
        }
    }
    // 2. Fallback: IORegistry EDID property on IOMFB or CoreDisplay info dictionary
    if (pCDCreateInfoDict) {
        CFDictionaryRef dictRef = pCDCreateInfoDict(displayID);
        if (dictRef) {
            NSDictionary *dict = (__bridge_transfer NSDictionary *)dictRef;
            NSData *edid = dict[@"IODisplayEDID"];
            if ([edid isKindOfClass:[NSData class]] && edid.length >= 128) {
                return edid;
            }
        }
    }
    return nil;
}

+ (NSDictionary<NSString *, id> *)applyVirtualEDID:(NSData *)edidData forDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    if (CGDisplayIsBuiltin(displayID)) {
        return @{ @"ok": @NO, @"message": @"安全保护：禁止对 MacBook 内建屏幕覆写 EDID" };
    }
    if (!pIOAVServiceCreateWithService || !pIOAVServiceSetVirtualEDIDMode) {
        return @{ @"ok": @NO, @"message": @"系统未导出 IOAVServiceSetVirtualEDIDMode 接口" };
    }
    if (edidData.length < 128 || (edidData.length % 128) != 0) {
        return @{ @"ok": @NO, @"message": @"EDID 数据长度不合法（必须是 128 字节整数倍）" };
    }
    io_service_t svc = findExternalIOAVService(displayID, NO);
    if (svc == IO_OBJECT_NULL) {
        return @{ @"ok": @NO, @"message": @"未找到外接屏的 DCPAVServiceProxy/IOAVService 节点" };
    }
    CFTypeRef avSvc = pIOAVServiceCreateWithService(kCFAllocatorDefault, svc);
    IOObjectRelease(svc);
    if (!avSvc) {
        return @{ @"ok": @NO, @"message": @"IOAVServiceCreateWithService 创建句柄失败" };
    }
    IOReturn ret = pIOAVServiceSetVirtualEDIDMode(avSvc, 1, (__bridge CFDataRef)edidData);
    CFRelease(avSvc);
    if (ret != kIOReturnSuccess) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"IOAVServiceSetVirtualEDIDMode 返回错误 0x%08x", ret] };
    }
    // Trigger HPD re-negotiation so macOS reads the injected virtual EDID
    [self forceHotPlugReinitForDisplay:displayID];
    return @{ @"ok": @YES, @"message": [NSString stringWithFormat:@"已原生注入 %lu 字节虚拟 EDID 并触发重连", (unsigned long)edidData.length] };
}

+ (NSDictionary<NSString *, id> *)restoreFactoryEDIDForDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    if (CGDisplayIsBuiltin(displayID)) {
        return @{ @"ok": @NO, @"message": @"内建屏幕无需还原 EDID" };
    }
    if (!pIOAVServiceCreateWithService || !pIOAVServiceSetVirtualEDIDMode) {
        return @{ @"ok": @NO, @"message": @"系统未导出 IOAVServiceSetVirtualEDIDMode 接口" };
    }
    io_service_t svc = findExternalIOAVService(displayID, NO);
    if (svc == IO_OBJECT_NULL) {
        return @{ @"ok": @NO, @"message": @"未找到外接屏的 IOAVService 节点" };
    }
    CFTypeRef avSvc = pIOAVServiceCreateWithService(kCFAllocatorDefault, svc);
    IOObjectRelease(svc);
    if (!avSvc) {
        return @{ @"ok": @NO, @"message": @"IOAVServiceCreateWithService 创建句柄失败" };
    }
    IOReturn ret = pIOAVServiceSetVirtualEDIDMode(avSvc, 0, NULL);
    CFRelease(avSvc);
    if (ret != kIOReturnSuccess) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"还原出厂 EDID 返回错误 0x%08x", ret] };
    }
    [self forceHotPlugReinitForDisplay:displayID];
    return @{ @"ok": @YES, @"message": @"已还原出厂 EDID 并触发重连" };
}

+ (NSDictionary<NSString *, id> *)forceHotPlugReinitForDisplay:(CGDirectDisplayID)displayID {
    ensureSymbolsLoaded();
    if (CGDisplayIsBuiltin(displayID)) {
        return @{ @"ok": @NO, @"message": @"安全保护：禁止对内建屏幕执行 HPD 软重连" };
    }
    if (!pIOAVControllerCreateWithService || !pIOAVControllerForceHotPlugDetect) {
        return @{ @"ok": @NO, @"message": @"系统未导出 IOAVControllerForceHotPlugDetect 接口" };
    }
    io_service_t svc = findExternalIOAVService(displayID, YES);
    if (svc == IO_OBJECT_NULL) {
        return @{ @"ok": @NO, @"message": @"未找到外接屏的 DCPAVControllerProxy/IOAVController 节点" };
    }
    CFTypeRef ctrl = pIOAVControllerCreateWithService(kCFAllocatorDefault, svc);
    IOObjectRelease(svc);
    if (!ctrl) {
        return @{ @"ok": @NO, @"message": @"IOAVControllerCreateWithService 创建句柄失败" };
    }
    IOReturn ret = pIOAVControllerForceHotPlugDetect(ctrl);
    CFRelease(ctrl);
    if (ret != kIOReturnSuccess) {
        return @{ @"ok": @NO, @"message": [NSString stringWithFormat:@"HPD 软重连返回错误 0x%08x", ret] };
    }
    return @{ @"ok": @YES, @"message": @"已发送 HPD 软重连脉冲（无需拔插线）" };
}

+ (void)registerReconfigCallback:(HCReconfigCallback)callback userInfo:(void * _Nullable)userInfo {
    CGDisplayRegisterReconfigurationCallback(callback, userInfo);
}

+ (void)unregisterReconfigCallback:(HCReconfigCallback)callback userInfo:(void * _Nullable)userInfo {
    CGDisplayRemoveReconfigurationCallback(callback, userInfo);
}

@end
