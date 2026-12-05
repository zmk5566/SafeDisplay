#ifndef DISPLAY_BRIDGE_H
#define DISPLAY_BRIDGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (*HCReconfigCallback)(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void * _Nullable userInfo);

@interface HCDisplayBridge : NSObject

+ (NSArray<NSDictionary<NSString *, id> *> *)listDisplays;
+ (NSArray<NSDictionary<NSString *, id> *> *)listLogicalModesForDisplay:(CGDirectDisplayID)displayID;
+ (NSArray<NSDictionary<NSString *, id> *> *)listPhysicalModesForDisplay:(CGDirectDisplayID)displayID;
+ (NSArray<NSDictionary<NSString *, id> *> *)listIOMFBColorElementsForDisplay:(CGDirectDisplayID)displayID;

+ (NSDictionary<NSString *, id> *)setLogicalMode:(int32_t)modeNumber forDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)setPhysicalModeAtIndex:(NSInteger)index forDisplay:(CGDirectDisplayID)displayID NS_SWIFT_NAME(setPhysicalMode(at:forDisplay:));
+ (NSDictionary<NSString *, id> *)setPhysicalColorModeString:(NSString *)colorMode forDisplay:(CGDirectDisplayID)displayID;

+ (NSDictionary<NSString *, id> *)getHDRStateForDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)setHDREnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID;

+ (NSDictionary<NSString *, id> *)getDitherStateForDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)setDitherEnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID;

+ (NSDictionary<NSString *, id> *)setForceFRLEnabled:(BOOL)enabled forDisplay:(CGDirectDisplayID)displayID;

+ (nullable NSData *)readEDIDForDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)applyVirtualEDID:(NSData *)edidData forDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)restoreFactoryEDIDForDisplay:(CGDirectDisplayID)displayID;
+ (NSDictionary<NSString *, id> *)forceHotPlugReinitForDisplay:(CGDirectDisplayID)displayID;

+ (void)registerReconfigCallback:(HCReconfigCallback)callback userInfo:(void * _Nullable)userInfo;
+ (void)unregisterReconfigCallback:(HCReconfigCallback)callback userInfo:(void * _Nullable)userInfo;

@end

NS_ASSUME_NONNULL_END

#endif /* DISPLAY_BRIDGE_H */
