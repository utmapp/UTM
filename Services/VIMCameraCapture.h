//
// From VirtualIntelMacOnAppleSilicon 2.3.3 (63a0b6072a), Source/VirtualIntelMac/VIMCameraCapture.h
// Copyright (c) nfzerox. MIT License.
//
// Without the functions that read VirtualIntelMac's configuration.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Feeds the host's cameras to QEMU's `usb-camera` over its chardev's unix socket.
@interface VIMCameraCapture : NSObject
/// The host's cameras: `Name`, `UID` and `BuiltIn` (yes or no). The user's default camera is
/// first and those that give no picture now (a closed laptop's) are last.
+ (NSArray<NSDictionary<NSString *,NSString *> *> *)hostCameras;
/// Only the camera `uid` if it is connected, otherwise all of them.
+ (NSArray<NSDictionary<NSString *,NSString *> *> *)hostCamerasForUID:(nullable NSString *)uid NS_SWIFT_NAME(hostCameras(forUID:));
/// Motion-JPEG frames to offer the guest, fixed at launch: 1920x1080 and 1280x720 (2) when the
/// host camera makes 1080p, only 1280x720 (1) when it makes 720p, none below that.
+ (unsigned)mjpegFramesForCameraUID:(NSString *)uid;
- (void)startWithSocketPath:(NSString *)path functions:(NSUInteger)functions guestOpened:(nullable void (^)(NSString *uid))guestOpened log:(nullable void (^)(NSString *message))log;
/// `mode` is `autosense` (a camera runs only while the guest uses it), `constant` or `testpattern`.
- (void)updateWithCameras:(NSArray<NSDictionary<NSString *,NSString *> *> *)cameras mode:(NSString *)mode preferredUID:(NSString *)uid enabled:(BOOL)enabled;
- (void)stop;
@property unsigned frameRate;
@property(copy,nullable) void (^autosenseActivityChanged)(BOOL active);
@property(copy,nullable) void (^driverChanged)(BOOL loaded);
@end

NS_ASSUME_NONNULL_END
