#import <Foundation/Foundation.h>

// Call on the build worker. SDK data is extracted locally, never executed.
NSString *TMCPrepareSDK(NSBundle *bundle, NSString *cacheRoot, NSError **error);

// 注册表里的可选 SDK 版本（按注册表顺序）：16.4 随包内嵌，其余按需下载。
NSArray<NSString *> *TMCSupportedSDKVersions(void);
BOOL TMCSDKVersionIsSupported(NSString *version);

// 按需下载资源对应的解压目录；未知资源标识返回 nil。
NSString *TMCSDKResourceInstallDirectory(NSString *resource);

// Supported embedded SDK IDs and project overrides; nil settings means validation failed.
NSDictionary *TMCSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error);
NSString *TMCPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version, NSError **error);

// Status only: never downloads or extracts on the UI thread.
BOOL TMCSDKIsInstalled(NSBundle *bundle, NSString *cacheRoot, NSString *version);

// Available for selection: installed, bundled, or a locally verified pinned archive.
BOOL TMCSDKIsAvailable(NSBundle *bundle, NSString *cacheRoot, NSString *version);

// 当前真正可编译的 SDK 版本（注册表顺序）：随包内嵌、已解压或已校验下载包才算。
// 供远程状态接口与界面列 SDK 用，避免各处写死版本清单。
NSArray<NSString *> *TMCSDKAvailableVersions(NSBundle *bundle, NSString *cacheRoot);
