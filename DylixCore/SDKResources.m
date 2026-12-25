#import "SDKResources.h"
#import "ArchiveImport.h"
// DXResourceStore.h lives in DylixAI/ObjC/Resources/DXResourceStore.h/.m
// (copied verbatim from the original tree 2026-11-11, G-4); it must be
// on the header search path (Dylix target HEADER_SEARCH_PATHS) before
// DylixCore compiles; do not stub it. See DylixCore/TOOLCHAIN.md §5.
#import "DXResourceStore.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *SDKError(NSString *message){return [NSError errorWithDomain:@"TweakForgeSDK" code:4 userInfo:@{NSLocalizedDescriptionKey:message}];}
// 一行一个可选 SDK：16.4 随包内嵌（stem=SDK）；其余为按需下载资源，
// 包名为 <stem>.zip、清单为 <stem>Resource.plist（缺清单时该版本不可编译）。
static NSDictionary *SDKRegistry(void){
 static NSDictionary *table;static dispatch_once_t once;
 dispatch_once(&once,^{table=@{
   @"16.4":@{@"stem":@"SDK",@"bundled":@YES},
   @"26.0":@{@"stem":@"SDK26",@"bundled":@NO,@"resource":@"sdk26"},
   @"27.2":@{@"stem":@"SDK27",@"bundled":@NO,@"resource":@"sdk27"},
   @"27.3":@{@"stem":@"SDK273",@"bundled":@NO,@"resource":@"sdk273"},
 };});
 return table;
}
NSArray<NSString *> *TMCSupportedSDKVersions(void){return [SDKRegistry().allKeys sortedArrayUsingSelector:@selector(compare:)];}
BOOL TMCSDKVersionIsSupported(NSString *version){return [version isKindOfClass:NSString.class]&&SDKRegistry()[version]!=nil;}
NSString *TMCSDKResourceInstallDirectory(NSString *resource){
 if(![resource isKindOfClass:NSString.class])return nil;
 for(NSString *version in SDKRegistry()){NSDictionary *meta=SDKRegistry()[version];if([meta[@"resource"] isEqual:resource])return [DXResourceStore.directory stringByAppendingPathComponent:[meta[@"stem"] stringByAppendingString:@"Installed"]];}
 return nil;
}
NSDictionary *TMCSDKBuildSettings(NSDictionary *config,NSUserDefaults *defaults,NSError **error){
 id sdk=config[@"sdkVersion"]?:[defaults objectForKey:@"StudioSDKVersion"]?:@"27.3";
 id minimum=config[@"deploymentTarget"]?:[defaults objectForKey:@"StudioDeploymentTarget"]?:@"15.0";
 if(![sdk isKindOfClass:NSString.class]||!TMCSDKVersionIsSupported(sdk)){if(error)*error=SDKError([NSString stringWithFormat:@"SDK 请选择 iOS %@",[TMCSupportedSDKVersions() componentsJoinedByString:@" / "]]);return nil;}
 NSRegularExpression *versionPattern=[NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,2}\\.[0-9]{1,2}(?:\\.[0-9]{1,2})?$" options:0 error:nil];
 if(![minimum isKindOfClass:NSString.class]||![versionPattern firstMatchInString:minimum options:0 range:NSMakeRange(0,[minimum length])]){if(error)*error=SDKError(@"最低系统版本格式如 15.0、16.4 或 26.0");return nil;}
 if([minimum compare:@"15.0" options:NSNumericSearch]==NSOrderedAscending||[minimum compare:sdk options:NSNumericSearch]==NSOrderedDescending){if(error)*error=SDKError([NSString stringWithFormat:@"最低系统版本应在 15.0 到 %@ 之间；这是当前内嵌工具链支持范围。",sdk]);return nil;}
 return @{@"sdkVersion":sdk,@"deploymentTarget":minimum};
}
NSString *TMCPrepareSDK(NSBundle *bundle,NSString *cacheRoot,NSError **error){return TMCPrepareSelectedSDK(bundle,cacheRoot,@"27.3",error);}
NSString *TMCPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,NSError **error) {
    NSDictionary *meta=SDKRegistry()[version];
    if(![meta isKindOfClass:NSDictionary.class]){if(error)*error=SDKError(@"内置 SDK 版本不受支持");return nil;}
    NSString *stem=meta[@"stem"];BOOL bundled=[meta[@"bundled"] boolValue];NSString *resource=meta[@"resource"];
    @synchronized(NSBundle.class) {
        NSFileManager *fm=NSFileManager.defaultManager;
        NSString *archive=[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]];
        BOOL optional=!bundled&&![fm fileExistsAtPath:archive];
        NSDictionary *manifest=[NSDictionary dictionaryWithContentsOfFile:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
        NSString *digest=manifest[@"sha256"];
        if(![digest isKindOfClass:NSString.class]||digest.length!=64||[digest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound) {
            if(error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:1 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"当前版本未包含 iOS %@ SDK 清单，请更新 Dylix 或改选已安装的 SDK。",version]}];
            return nil;
        }
        NSString *root=[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"];
        if(optional)root=TMCSDKResourceInstallDirectory(resource);
        NSString *destination=[root stringByAppendingPathComponent:digest];
        NSString *marker=[destination stringByAppendingPathComponent:@".complete"];
        if([[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"usr/include/stdio.h"]])return destination;
        if(optional){
            NSString *old=[[[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"] stringByAppendingPathComponent:digest] stringByStandardizingPath];
            if([[NSString stringWithContentsOfFile:[old stringByAppendingPathComponent:@".complete"] encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[fm fileExistsAtPath:[old stringByAppendingPathComponent:@"usr/include/stdio.h"]]){
                [fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
                if([fm moveItemAtPath:old toPath:destination error:nil])return destination;
                return old; // Preserve a valid old extraction if migration cannot complete.
            }
        }
        if(optional){
            archive=[DXResourceStore verifiedPath:resource error:nil];
            if(!archive){
                if(![DXResourceStore entry:resource]){if(error)*error=SDKError([NSString stringWithFormat:@"安装工具中暂无 iOS %@ SDK，当前版本未随包提供该下载项。",version]);return nil;}
                if(NSThread.isMainThread){if(error)*error=SDKError([NSString stringWithFormat:@"请先从“安装工具”下载 iOS %@ SDK。",version]);return nil;}
                dispatch_semaphore_t ready=dispatch_semaphore_create(0);__block NSString *downloaded=nil;__block NSError *failure=nil;
                [DXResourceStore.shared fetch:resource completion:^(NSString *path,NSError *e){downloaded=path;failure=e;dispatch_semaphore_signal(ready);}];
                if(dispatch_semaphore_wait(ready,dispatch_time(DISPATCH_TIME_NOW,1810*NSEC_PER_SEC))!=0){if(error)*error=SDKError(@"SDK 下载等待超时；请在安装工具页查看状态后重试构建。");return nil;}
                if(!downloaded){if(error)*error=failure;return nil;}archive=downloaded;
            }
        }
        NSData *data=[NSData dataWithContentsOfFile:archive options:NSDataReadingMappedIfSafe error:error];
        if(!data)return nil;
        unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
        NSMutableString *actual=[NSMutableString new];for(NSUInteger i=0;i<sizeof(hash);i++)[actual appendFormat:@"%02x",hash[i]];
        if(![actual isEqual:digest]) {
            if(error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:2 userInfo:@{NSLocalizedDescriptionKey:@"内置 SDK 校验失败，请重新安装软件。"}];
            return nil;
        }
        if(![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error])return nil;
        NSString *staging=[root stringByAppendingPathComponent:[@"preparing-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if(!TMCExtractArchive([NSURL fileURLWithPath:archive],[NSURL fileURLWithPath:staging],nil,nil,nil,error)){[fm removeItemAtPath:staging error:nil];return nil;}
        NSDictionary *settings=[NSDictionary dictionaryWithContentsOfFile:[staging stringByAppendingPathComponent:@"SDKSettings.plist"]];
        BOOL ok=[settings[@"Version"] isEqual:version]&&[fm fileExistsAtPath:[staging stringByAppendingPathComponent:@"usr/include/stdio.h"]];
        if(!ok&&error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:3 userInfo:@{NSLocalizedDescriptionKey:@"内置 SDK 缺少必要头文件。"}];
        if(ok)ok=[digest writeToFile:[staging stringByAppendingPathComponent:@".complete"] atomically:YES encoding:NSUTF8StringEncoding error:error];
        if(ok){[fm removeItemAtPath:destination error:nil];ok=[fm moveItemAtPath:staging toPath:destination error:error];}
        if(!ok){[fm removeItemAtPath:staging error:nil];return nil;}
        return destination;
    }
}

BOOL TMCSDKIsInstalled(NSBundle *bundle,NSString *cacheRoot,NSString *version){
 NSDictionary *meta=SDKRegistry()[version];if(![meta isKindOfClass:NSDictionary.class])return NO;NSString *stem=meta[@"stem"];
 // Bundled SDKs are ready offline; extracted optional SDKs need a matching marker.
 if([NSFileManager.defaultManager fileExistsAtPath:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]]])return YES;
 NSDictionary *m=[NSDictionary dictionaryWithContentsOfFile:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];NSString *digest=m[@"sha256"];if(digest.length!=64)return NO;
 NSMutableArray *bases=[NSMutableArray new];NSString *installed=TMCSDKResourceInstallDirectory(meta[@"resource"]);if(installed)[bases addObject:installed];[bases addObject:[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"]];
 for(NSString *base in bases){NSString *root=[base stringByAppendingPathComponent:digest];if([[NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@".complete"] encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingPathComponent:@"usr/include/stdio.h"]])return YES;}return NO;
}

BOOL TMCSDKIsAvailable(NSBundle *bundle,NSString *cacheRoot,NSString *version){
 if(TMCSDKIsInstalled(bundle,cacheRoot,version))return YES;
 NSDictionary *meta=SDKRegistry()[version];if(![meta isKindOfClass:NSDictionary.class])return NO;
 NSString *resource=meta[@"resource"];if(![resource isKindOfClass:NSString.class])return NO;
 // 已校验的下载包即可选择：构建时由 TMCPrepareSelectedSDK 解压到 <stem>Installed。
 return [DXResourceStore verifiedPath:resource error:nil]!=nil;
}
NSArray<NSString *> *TMCSDKAvailableVersions(NSBundle *bundle,NSString *cacheRoot){
 // 只做 stat，不做 SHA-256：该接口由远程状态与界面在主线程调用。
 NSMutableArray *out=[NSMutableArray new];NSFileManager *fm=NSFileManager.defaultManager;
 for(NSString *version in TMCSupportedSDKVersions()){
  if(TMCSDKIsInstalled(bundle,cacheRoot,version)){[out addObject:version];continue;}
  NSDictionary *meta=SDKRegistry()[version];NSString *resource=meta[@"resource"];if(![resource isKindOfClass:NSString.class])continue;
  NSDictionary *entry=[DXResourceStore entry:resource];NSString *path=entry?[[DXResourceStore directory] stringByAppendingPathComponent:entry[@"file"]]:nil;
  NSDictionary *attributes=path?[fm attributesOfItemAtPath:path error:nil]:nil;
  if([attributes[NSFileType] isEqual:NSFileTypeRegular]&&[attributes[NSFileSize] unsignedLongLongValue]==[entry[@"bytes"] unsignedLongLongValue])[out addObject:version];
 }
 return out.copy;
}
