// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#include <stdio.h>

// 内嵌 LLD 链接出的独立产物：裸 arm64 MH_EXECUTE 映像，或可归档成未签名 IPA 的
// 最小 .app 包。这里不涉及任何包管理器；生成的 IPA 不带签名。
// 移植自 dylix-src/App/AppPackage.h/.m，仅适配 DylixCore 的目录布局。

FOUNDATION_EXPORT NSString *TMCOutputKindForConfig(NSDictionary *config);

// 解析字节安全的包元数据。非法显式值已在工程校验阶段拒绝；这里再做兜底，
// 保证构建不会写出不可用的 Info.plist。
FOUNDATION_EXPORT NSDictionary *TMCAppBundleMetadata(NSDictionary *config, NSString *product, NSString *minimumOS);

// 用已落地的可执行文件与 appResources 组装 <build>/<executable>.app。
// appPath 可选，用于回传创建的包路径。
FOUNDATION_EXPORT BOOL TMCAssembleAppBundle(NSString *build, NSString *stagedExecutable, NSDictionary *metadata,
                                           NSDictionary *config, NSString *projectRoot, NSString **appPath,
                                           FILE *log, NSError **error);

// 用已链接的 libarchive 写出未签名 Payload/<name>.app 目录树的 IPA。
FOUNDATION_EXPORT BOOL TMCWriteIPA(NSString *appBundlePath, NSString *ipaPath, NSError **error);
