#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreTelephony/CTCarrier.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <sys/time.h>
#import <string.h>
#import <substrate.h>
#import "NDTweakState.h"
#import "NDSafeLoad.h"
#import "NDDeviceCatalog+Metrics.h"

static NSString *NDMappedRadioAccess(NSString *r) {
    if (!r.length) return nil;
    if ([r isEqualToString:@"LTE"]) return CTRadioAccessTechnologyLTE;
    if ([r isEqualToString:@"WCDMA"]) return CTRadioAccessTechnologyWCDMA;
    if ([r isEqualToString:@"NR"]) return @"NR";
    if ([r isEqualToString:@"NRNSA"]) return @"NRNSA";
    if ([r isEqualToString:@"GPRS"]) return CTRadioAccessTechnologyGPRS;
    if ([r isEqualToString:@"Edge"]) return CTRadioAccessTechnologyEdge;
    if ([r isEqualToString:@"HSDPA"]) return CTRadioAccessTechnologyHSDPA;
    return CTRadioAccessTechnologyLTE;
}

static BOOL NDApplyCarrierSpoof(NDTweakState *st) {
    return [st shouldSpoof] && (st.config.fakeCarrier || NDIsPrizePicksHost());
}

%group NDModelVersionObjC
%hook UIDevice
- (NSString *)model {
    NDTweakState *st = [NDTweakState shared];
    if ([st shouldSpoof] && st.profile.ProductType.length && (st.config.fakeDeviceModel || NDIsPrizePicksHost())) {
        if ([st.profile.ProductType hasPrefix:@"iPad"]) return @"iPad";
        return @"iPhone";
    }
    return %orig;
}

- (NSString *)localizedModel {
    NDTweakState *st = [NDTweakState shared];
    if ([st shouldSpoof] && st.profile.ProductType.length && (st.config.fakeDeviceModel || NDIsPrizePicksHost())) {
        if ([st.profile.ProductType hasPrefix:@"iPad"]) return @"iPad";
        return @"iPhone";
    }
    return %orig;
}

- (NSString *)systemVersion {
    NDTweakState *st = [NDTweakState shared];
    if ([st shouldSpoof] && st.profile.SystemVer.length && (st.config.fakeSystemVer || NDIsPrizePicksHost())) {
        return st.profile.SystemVer;
    }
    return %orig;
}

- (NSString *)systemName {
    return %orig;
}

- (id)_deviceInfoForKey:(NSString *)key {
    NDTweakState *st = [NDTweakState shared];
    if ([st shouldSpoof] && [key isKindOfClass:[NSString class]]) {
        if (st.config.fakeDeviceModel || st.identityHost || NDIsPrizePicksHost()) {
            if (([key isEqualToString:@"ProductType"] || [key isEqualToString:@"CompatibleProductType"])
                && st.profile.ProductType.length) {
                return st.profile.ProductType;
            }
            if ([key isEqualToString:@"HardwareModel"] || [key isEqualToString:@"HWModelStr"]) {
                NSString *board = [NDDeviceCatalog boardIdForProductType:st.profile.ProductType];
                if (board.length) return board;
            }
        }
        if ((st.config.fakeSystemVer || st.identityHost) && [key isEqualToString:@"ProductVersion"]
            && st.profile.SystemVer.length) {
            return st.profile.SystemVer;
        }
    }
    return %orig;
}
%end

%hook CTCarrier
- (NSString *)carrierName {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st) && st.profile.Carrier.length) {
        return st.profile.Carrier;
    }
    return %orig;
}
- (NSString *)mobileCountryCode {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st) && st.profile.MCC.length) {
        return st.profile.MCC;
    }
    return %orig;
}
- (NSString *)mobileNetworkCode {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st) && st.profile.MNC.length) {
        return st.profile.MNC;
    }
    return %orig;
}
- (NSString *)isoCountryCode {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st)) {
        return @"us";
    }
    return %orig;
}
- (BOOL)allowsVOIP {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st)) return YES;
    return %orig;
}
%end

%hook CTTelephonyNetworkInfo
- (NSString *)currentRadioAccessTechnology {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st) && st.profile.RadioAccess.length) {
        NSString *m = NDMappedRadioAccess(st.profile.RadioAccess);
        if (m.length) return m;
    }
    return %orig;
}

- (NSDictionary *)serviceCurrentRadioAccessTechnology {
    NDTweakState *st = [NDTweakState shared];
    if (NDApplyCarrierSpoof(st) && st.profile.RadioAccess.length) {
        NSString *mapped = NDMappedRadioAccess(st.profile.RadioAccess);
        NSDictionary *orig = %orig;
        if (mapped.length && [orig isKindOfClass:[NSDictionary class]] && orig.count) {
            NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:orig.count];
            for (id key in orig) {
                out[key] = mapped;
            }
            return out;
        }
        if (mapped.length) return @{@"0000000100000001": mapped};
    }
    return %orig;
}

- (CTCarrier *)subscriberCellularProvider {
    return %orig; // CTCarrier property hooks cover fields
}

- (NSDictionary *)serviceSubscriberCellularProviders {
    return %orig;
}
%end
%end // NDModelVersionObjC

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int hooked_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    NDTweakState *st = [NDTweakState shared];
    if ([st shouldSpoof] && name && oldp && oldlenp) {
        if (st.config.fakeDeviceModel) {
            const char *spoof = NULL;
            if (strcmp(name, "hw.machine") == 0 && st.profile.HardwareMachine.length) {
                spoof = st.profile.HardwareMachine.UTF8String;
            } else if (strcmp(name, "hw.model") == 0 && st.profile.HardwareMachine.length) {
                spoof = st.profile.HardwareMachine.UTF8String;
            }
            if (spoof) {
                size_t len = strlen(spoof) + 1;
                if (*oldlenp < len) {
                    *oldlenp = len;
                    return 0;
                }
                memcpy(oldp, spoof, len);
                *oldlenp = len;
                return 0;
            }
        }
        if (strcmp(name, "kern.boottime") == 0 && st.profile.BootTime > 0) {
            struct timeval tv;
            memset(&tv, 0, sizeof(tv));
            tv.tv_sec = (time_t)st.profile.BootTime;
            tv.tv_usec = 0;
            if (*oldlenp < sizeof(tv)) {
                *oldlenp = sizeof(tv);
                return 0;
            }
            memcpy(oldp, &tv, sizeof(tv));
            *oldlenp = sizeof(tv);
            return 0;
        }
        if (st.config.fakeDeviceModel && (strcmp(name, "hw.memsize") == 0 || strcmp(name, "hw.physmem") == 0)) {
            uint64_t mem = st.profile.PhysicalMemory > 0
                ? st.profile.PhysicalMemory
                : [NDDeviceCatalog memoryBytesForProductType:st.profile.ProductType];
            if (mem > 0) {
                if (*oldlenp < sizeof(mem)) {
                    *oldlenp = sizeof(mem);
                    return 0;
                }
                memcpy(oldp, &mem, sizeof(mem));
                *oldlenp = sizeof(mem);
                return 0;
            }
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int (*orig_uname)(struct utsname *);
static int hooked_uname(struct utsname *buf) {
    int ret = orig_uname(buf);
    NDTweakState *st = [NDTweakState shared];
    if (ret == 0 && buf && [st shouldSpoof] && st.config.fakeDeviceModel && st.profile.HardwareMachine.length) {
        strncpy(buf->machine, st.profile.HardwareMachine.UTF8String, sizeof(buf->machine) - 1);
        buf->machine[sizeof(buf->machine) - 1] = '\0';
    }
    return ret;
}

%ctor {
    // Venmo: IDFA/IDFV + akc only — skip model/systemVersion/carrier ObjC hooks.
    if (NDIsVenmoHost()) return;
    // ObjC model/systemVersion/carrier go into target apps (pz on first main turn).
    // sysctl/uname stay SpringBoard/CommCenter only — SIGILL in Venmo/pz on iOS 18 + ElleKit.
    NDRunAfterUIKitReady(^{
        [[NDTweakState shared] reload];
        if (NDIsPrizePicksHost() && ![[NDTweakState shared] shouldSpoof]) return;
        %init(NDModelVersionObjC);
    });
    NDRunRiskyCHooksAfterUIKitReady(^{
        MSHookFunction((void *)sysctlbyname, (void *)hooked_sysctlbyname, (void **)&orig_sysctlbyname);
        MSHookFunction((void *)uname, (void *)hooked_uname, (void **)&orig_uname);
    });
}
