#ifndef POWER_UI_PRIVATE_API_H
#define POWER_UI_PRIVATE_API_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, STPowerUIChargeAvailabilityReason) {
    STPowerUIChargeAvailabilityReasonAvailable = 0,
    STPowerUIChargeAvailabilityReasonUnsupportedSystem,
    STPowerUIChargeAvailabilityReasonUnsupportedArchitecture,
    STPowerUIChargeAvailabilityReasonFrameworkUnavailable,
    STPowerUIChargeAvailabilityReasonAPIUnavailable,
    STPowerUIChargeAvailabilityReasonMCLUnsupported
};

@interface STPowerUIChargeCapability : NSObject
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, readonly) STPowerUIChargeAvailabilityReason reason;
@end

@interface STPowerUIChargeState : NSObject
@property (nonatomic, readonly, getter=hasValidState) BOOL validState;
@property (nonatomic, readonly) NSUInteger mclEnabledRawValue;
/// `-1` when the value could not be read.
@property (nonatomic, readonly) NSInteger mclLimit;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *availableChargeLimits;
@property (nonatomic, readonly) BOOL chargingOverrideAllowed;
@property (nonatomic, copy, readonly, nullable) NSString *errorMessage;
@end

/// Stable failure categories. The Swift layer maps these to localized copy so
/// the UI never shows raw PowerUI English.
typedef NS_ENUM(NSInteger, STPowerUIChargeWriteFailure) {
    STPowerUIChargeWriteFailureNone = 0,
    STPowerUIChargeWriteFailureUnsupportedLimit,
    STPowerUIChargeWriteFailureUnavailable,
    STPowerUIChargeWriteFailureVerificationFailed,
    STPowerUIChargeWriteFailureRejected
};

@interface STPowerUIChargeWriteResult : NSObject
@property (nonatomic, readonly, getter=didSucceed) BOOL succeeded;
@property (nonatomic, readonly) STPowerUIChargeWriteFailure failure;
@property (nonatomic, copy, readonly, nullable) NSString *errorMessage;
@end

/// Dynamically loads PowerUI. It never statically links the private framework.
@interface STPowerUIChargeBridge : NSObject
- (STPowerUIChargeCapability *)capability;
- (STPowerUIChargeState *)readState;
/// Sends one request. The caller owns user intent, revalidation, and de-duplication.
///
/// Chooses the native path: `temporarilyDisableMCL:` when a sub-100% charge
/// limit is active, otherwise `temporarilyEnableCharging:` when the system
/// reports the current charge pause is overridable (for example Optimized
/// Battery Charging paused at ~80% with the charge limit at 100%).
- (STPowerUIChargeWriteResult *)chargeToFullNow;
/// Restores the charge limit to `limit` (80...95), using `setMCLLimit:error:`
/// only when the saved limit differs from the target. The current persisted
/// limit is not a precondition: cancelling always applies the configured value.
- (STPowerUIChargeWriteResult *)restoreChargeLimit:(NSInteger)limit;
@end

NS_ASSUME_NONNULL_END

#endif
