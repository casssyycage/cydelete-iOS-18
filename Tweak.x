#include <spawn.h>
#include <signal.h>
#import <notify.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

extern char **environ;

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (NSString *)bundleIdentifier;
- (BOOL)isDeletable;
- (BOOL)isRestricted;
- (BOOL)isRemovableSystemApp;
@end

@interface SBApplicationInfo : NSObject
- (NSArray *)tags;
- (BOOL)isHidden;
- (BOOL)isSystemApplication;
- (NSString *)bundleIdentifier;
- (NSURL *)bundleURL;
- (NSString *)path;
@end

@interface SBApplication : NSObject
- (BOOL)isUninstallAllowed;
- (BOOL)isSystemApplication;
- (BOOL)isSystemOrInternalApplication;
- (NSString *)bundleIdentifier;
- (NSString *)displayName;
- (NSString *)path;
- (NSURL *)bundleURL;
- (int)pid;
- (SBApplicationInfo *)info;
@end

@interface SBIcon : NSObject
- (BOOL)isUninstallSupported;
- (BOOL)isUninstallAllowed;
- (BOOL)isApplicationIcon;
- (NSString *)applicationBundleID;
- (NSString *)displayNameForLocation:(NSInteger)location;
@end

@interface SBApplicationIcon : SBIcon
- (SBApplication *)application;
@end

@interface SBIconView : UIView
- (SBIcon *)icon;
@end

@interface SBHIconModel : NSObject
- (BOOL)isIconVisible:(SBIcon *)icon;
- (void)removeIcon:(SBIcon *)icon;
- (void)removeIconForIdentifier:(NSString *)identifier;
- (SBIcon *)applicationIconForBundleIdentifier:(NSString *)identifier;
- (SBIcon *)leafIconForIdentifier:(NSString *)identifier;
- (void)layout;
- (void)saveIconStateIfNeeded;
@end

@interface SBHIconManager : NSObject
- (BOOL)iconAllowsUninstall:(SBIcon *)icon;
- (BOOL)isUninstallingSystemAppsRestricted;
- (void)uninstallIcon:(SBIcon *)icon;
- (void)uninstallIcon:(SBIcon *)icon animate:(BOOL)animate;
- (void)uninstallIcon:(SBIcon *)icon animate:(BOOL)animate completion:(void (^)(void))completion;
- (void)iconCloseBoxTapped:(SBIconView *)iconView;
- (void)removeIcon:(SBIcon *)icon;
- (SBIcon *)iconForIdentifier:(NSString *)identifier;
- (void)compactAndLayoutAllLists;
- (void)noteIconStateChangedExternally;
- (SBHIconModel *)iconModel;
@end

@interface SBIconController : NSObject
+ (instancetype)sharedInstance;
+ (instancetype)sharedInstanceIfExists;
- (BOOL)isUninstallSupportedForIcon:(SBIcon *)icon;
- (SBHIconManager *)iconManager;
- (id)model;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (SBApplication *)applicationWithBundleIdentifier:(NSString *)bundleIdentifier;
- (void)uninstallApplication:(SBApplication *)application;
- (void)requestUninstallApplicationWithBundleIdentifier:(NSString *)bundleIdentifier options:(id)options completion:(id)completion;
@end

#define kCDPrefsID CFSTR("com.gymaxim.cydelete")
#define kCDPrefsReload CFSTR("com.gymaxim.cydelete/reloadSettings")
#define kCDQueueDirectory @"/var/mobile/Library/CyDelete"
#define kCDHiddenAppsPath @"/var/mobile/Library/Preferences/com.gymaxim.cydelete.hidden.plist"
#define kCDLegacyHiddenAppsPath @"/private/var/mobile/Library/Preferences/com.tonyciroussel.CydeleteHiddensApps.plist"

static BOOL isEnabled = YES;
static BOOL allowApple = YES;
static BOOL protectPackageManagers = YES;
static BOOL protectJailbreakApps = YES;
static BOOL CDHandlingUninstall = NO;

static NSString *CDJBRoot(NSString *path) {
	static NSString *root;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		NSString *env = NSProcessInfo.processInfo.environment[@"JB_ROOT_PATH"];
		if (env.length > 0 && ![env isEqualToString:@"/"]) {
			root = env;
		} else {
			NSFileManager *fm = [NSFileManager defaultManager];
			if ([fm fileExistsAtPath:@"/var/jb/usr/bin/dpkg"] ||
			    [fm fileExistsAtPath:@"/var/jb/usr/lib/TweakInject"] ||
			    [fm fileExistsAtPath:@"/var/jb/Library/MobileSubstrate"]) {
				root = @"/var/jb";
			} else {
				root = @"";
			}
		}
	});
	if (path.length == 0)
		return root ?: @"";
	if (![path hasPrefix:@"/"])
		path = [@"/" stringByAppendingString:path];
	return [root stringByAppendingString:path];
}

static NSBundle *CDBundle(void) {
	static NSBundle *bundle;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		NSArray *candidates = @[
			CDJBRoot(@"/Library/PreferenceBundles/CyDelete.bundle"),
			@"/var/jb/Library/PreferenceBundles/CyDelete.bundle",
			@"/Library/PreferenceBundles/CyDelete.bundle"
		];
		for (NSString *path in candidates) {
			NSBundle *candidate = [NSBundle bundleWithPath:path];
			if (candidate) {
				bundle = candidate;
				break;
			}
		}
	});
	return bundle;
}

static NSString *CDLoc(NSString *key, NSString *fallback) {
	NSString *value = [CDBundle() localizedStringForKey:key value:fallback table:nil];
	return value.length ? value : fallback;
}

static NSMutableDictionary *CDHiddenApps(void) {
	NSMutableDictionary *hidden = [NSMutableDictionary dictionaryWithContentsOfFile:kCDHiddenAppsPath];
	if (!hidden)
		hidden = [NSMutableDictionary dictionaryWithContentsOfFile:kCDLegacyHiddenAppsPath];
	if (!hidden)
		hidden = [NSMutableDictionary dictionary];
	return hidden;
}

static void CDSaveHiddenApps(NSDictionary *hidden) {
	[hidden writeToFile:kCDHiddenAppsPath atomically:YES];
}

static BOOL CDIsHidden(NSString *bundleID) {
	if (bundleID.length == 0)
		return NO;
	return CDHiddenApps()[bundleID] != nil;
}

static void CDHideApplication(NSString *bundleID, NSString *displayName) {
	if (bundleID.length == 0)
		return;
	NSMutableDictionary *hidden = CDHiddenApps();
	hidden[bundleID] = displayName.length ? displayName : bundleID;
	CDSaveHiddenApps(hidden);
}

static NSArray<NSString *> *CDPackageManagerIDs(void) {
	return @[
		@"com.saurik.Cydia",
		@"org.coolstar.Sileo",
		@"org.coolstar.SileoNightly",
		@"org.coolstar.sileo",
		@"xyz.willy.Zebra",
		@"com.apptapp.Installer",
		@"com.apptapp.installer"
	];
}

static NSArray<NSString *> *CDJailbreakAppIDs(void) {
	return @[
		@"science.xnu.undecimus",
		@"com.opa334.Dopamine",
		@"com.opa334.Dopamine-roothide",
		@"org.coolstar.electra",
		@"org.coolstar.taurine",
		@"in.palera.palera1nLoader",
		@"in.palera.loader",
		@"com.opa334.TrollStore",
		@"com.opa334.TrollStoreLite",
		@"com.apple.Preferences"
	];
}

static BOOL CDIsProtected(NSString *bundleID) {
	if (bundleID.length == 0)
		return YES;
	if ([bundleID isEqualToString:@"com.apple.Preferences"])
		return YES;
	if (protectPackageManagers && [CDPackageManagerIDs() containsObject:bundleID])
		return YES;
	if (protectJailbreakApps && [CDJailbreakAppIDs() containsObject:bundleID])
		return YES;
	return NO;
}

static BOOL CDShouldAllowUninstall(NSString *bundleID) {
	if (!isEnabled || bundleID.length == 0)
		return NO;
	if (CDIsProtected(bundleID))
		return NO;
	if (!allowApple && [bundleID hasPrefix:@"com.apple."])
		return NO;
	return YES;
}

static NSString *CDAppPath(SBApplication *application) {
	if (!application)
		return nil;
	if ([application respondsToSelector:@selector(path)]) {
		NSString *path = application.path;
		if (path.length)
			return path;
	}
	if ([application respondsToSelector:@selector(bundleURL)]) {
		NSString *path = application.bundleURL.path;
		if (path.length)
			return path;
	}
	SBApplicationInfo *info = nil;
	if ([application respondsToSelector:@selector(info)])
		info = application.info;
	if ([info respondsToSelector:@selector(bundleURL)])
		return info.bundleURL.path;
	if ([info respondsToSelector:@selector(path)])
		return info.path;
	return nil;
}

static NSString *CDBundleIDForIcon(SBIcon *icon) {
	if (!icon)
		return nil;
	if ([icon respondsToSelector:@selector(applicationBundleID)]) {
		NSString *bundleID = icon.applicationBundleID;
		if ([bundleID isKindOfClass:[NSString class]] && bundleID.length)
			return bundleID;
	}
	if ([icon respondsToSelector:@selector(application)]) {
		SBApplication *application = [(SBApplicationIcon *)icon application];
		if ([application respondsToSelector:@selector(bundleIdentifier)])
			return application.bundleIdentifier;
	}
	return nil;
}

static SBApplication *CDApplicationForIcon(SBIcon *icon) {
	if ([icon respondsToSelector:@selector(application)]) {
		SBApplication *application = [(SBApplicationIcon *)icon application];
		if (application)
			return application;
	}
	NSString *bundleID = CDBundleIDForIcon(icon);
	if (bundleID.length == 0)
		return nil;
	Class controllerClass = %c(SBApplicationController);
	if ([controllerClass respondsToSelector:@selector(sharedInstance)])
		return [[controllerClass sharedInstance] applicationWithBundleIdentifier:bundleID];
	return nil;
}

static NSString *CDDisplayNameForIcon(SBIcon *icon) {
	if ([icon respondsToSelector:@selector(displayNameForLocation:)]) {
		NSString *name = [icon displayNameForLocation:0];
		if (name.length)
			return name;
	}
	return CDApplicationForIcon(icon).displayName;
}

static NSArray<NSString *> *CDDpkgInfoDirectories(void) {
	NSMutableArray *directories = [NSMutableArray array];
	NSArray *candidates = @[
		CDJBRoot(@"/var/lib/dpkg/info"),
		@"/var/jb/var/lib/dpkg/info",
		@"/var/lib/dpkg/info"
	];
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *path in candidates) {
		BOOL isDir = NO;
		if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir && ![directories containsObject:path])
			[directories addObject:path];
	}
	return directories;
}

static NSString *CDOwnerOfApplication(SBApplication *application) {
	static NSCache *cache;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		cache = [[NSCache alloc] init];
	});

	NSString *bundleID = application.bundleIdentifier;
	NSString *path = CDAppPath(application);
	NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", bundleID ?: @"", path ?: @""];
	NSString *cached = [cache objectForKey:cacheKey];
	if (cached)
		return cached;

	NSString *owner = @"Nobody";
	BOOL isSystem = [application respondsToSelector:@selector(isSystemApplication)] && application.isSystemApplication;
	if (!isSystem && [application respondsToSelector:@selector(isSystemOrInternalApplication)])
		isSystem = application.isSystemOrInternalApplication;
	if (!isSystem && [path hasPrefix:@"/Applications/"])
		isSystem = YES;
	if (!isSystem && [path containsString:@"/var/jb/"])
		isSystem = YES;

	if (!isSystem) {
		[cache setObject:@"AppStore" forKey:cacheKey];
		return @"AppStore";
	}

	if ([bundleID hasPrefix:@"com.apple."]) {
		[cache setObject:@"Apple" forKey:cacheKey];
		return @"Apple";
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *appLeaf = path.lastPathComponent;
	for (NSString *infoDir in CDDpkgInfoDirectories()) {
		NSString *directList = [infoDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.list", bundleID]];
		if ([fm fileExistsAtPath:directList]) {
			owner = bundleID;
			break;
		}

		NSArray *files = [fm contentsOfDirectoryAtPath:infoDir error:nil];
		for (NSString *file in files) {
			if (![file.pathExtension isEqualToString:@"list"])
				continue;
			NSString *fullPath = [infoDir stringByAppendingPathComponent:file];
			NSString *contents = [NSString stringWithContentsOfFile:fullPath encoding:NSUTF8StringEncoding error:nil];
			if (contents.length == 0)
				continue;
			BOOL matches = NO;
			if (path.length && [contents containsString:path])
				matches = YES;
			else if (appLeaf.length && [contents containsString:[@"/" stringByAppendingString:appLeaf]])
				matches = YES;
			if (matches) {
				NSString *package = [file stringByDeletingPathExtension];
				NSRange archRange = [package rangeOfString:@":"];
				if (archRange.location != NSNotFound)
					package = [package substringToIndex:archRange.location];
				owner = package;
				break;
			}
		}
		if (![owner isEqualToString:@"Nobody"])
			break;
	}

	[cache setObject:owner forKey:cacheKey];
	return owner;
}

static id CDIconManager(void) {
	Class controllerClass = %c(SBIconController);
	id controller = nil;
	if ([controllerClass respondsToSelector:@selector(sharedInstanceIfExists)])
		controller = [controllerClass sharedInstanceIfExists];
	if (!controller && [controllerClass respondsToSelector:@selector(sharedInstance)])
		controller = [controllerClass sharedInstance];
	if ([controller respondsToSelector:@selector(iconManager)])
		return [controller iconManager];
	return controller;
}

static void CDRemoveIconFromModel(SBIcon *icon, NSString *bundleID) {
	id manager = CDIconManager();
	if (!bundleID.length)
		bundleID = CDBundleIDForIcon(icon);
	id model = nil;
	if ([manager respondsToSelector:@selector(iconModel)])
		model = [manager iconModel];
	if (!model) {
		id controller = [%c(SBIconController) sharedInstance];
		if ([controller respondsToSelector:@selector(model)])
			model = [controller model];
	}
	if (!icon && bundleID.length) {
		if ([model respondsToSelector:@selector(applicationIconForBundleIdentifier:)])
			icon = [model applicationIconForBundleIdentifier:bundleID];
		else if ([manager respondsToSelector:@selector(iconForIdentifier:)])
			icon = [manager iconForIdentifier:bundleID];
	}

	if ([model respondsToSelector:@selector(removeIcon:)] && icon)
		[model removeIcon:icon];
	if ([model respondsToSelector:@selector(removeIconForIdentifier:)] && bundleID.length)
		[model removeIconForIdentifier:bundleID];
	if ([manager respondsToSelector:@selector(removeIcon:)] && icon)
		[manager removeIcon:icon];
	if ([manager respondsToSelector:@selector(compactAndLayoutAllLists)])
		[manager compactAndLayoutAllLists];
	if ([model respondsToSelector:@selector(layout)])
		[model layout];
	if ([model respondsToSelector:@selector(saveIconStateIfNeeded)])
		[model saveIconStateIfNeeded];
	if ([manager respondsToSelector:@selector(noteIconStateChangedExternally)])
		[manager noteIconStateChangedExternally];
}

static void CDEnqueueJob(NSDictionary *job) {
	NSFileManager *fm = [NSFileManager defaultManager];
	[fm createDirectoryAtPath:kCDQueueDirectory withIntermediateDirectories:YES attributes:nil error:nil];
	NSString *queuePath = [kCDQueueDirectory stringByAppendingPathComponent:@"queue.plist"];
	[job writeToFile:queuePath atomically:YES];
	notify_post("com.gymaxim.cydelete.work");

	NSArray *helpers = @[
		CDJBRoot(@"/usr/libexec/cydelete/cydeletehelper"),
		@"/var/jb/usr/libexec/cydelete/cydeletehelper",
		@"/usr/libexec/cydelete/cydeletehelper"
	];
	for (NSString *path in helpers) {
		if (![fm isExecutableFileAtPath:path])
			continue;
		pid_t pid = 0;
		const char *args[] = { path.fileSystemRepresentation, "--once", NULL };
		posix_spawn(&pid, path.fileSystemRepresentation, NULL, NULL, (char * const *)args, environ);
		break;
	}
}

static UIViewController *CDTopViewController(void) {
	UIWindow *window = nil;
	if (@available(iOS 15.0, *)) {
		for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
			if (![scene isKindOfClass:[UIWindowScene class]] || scene.activationState != UISceneActivationStateForegroundActive)
				continue;
			for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
				if (candidate.isKeyWindow) {
					window = candidate;
					break;
				}
			}
			if (window)
				break;
			window = ((UIWindowScene *)scene).windows.firstObject;
		}
	}
	if (!window) {
		for (UIWindow *candidate in [UIApplication sharedApplication].windows) {
			if (candidate.isKeyWindow) {
				window = candidate;
				break;
			}
		}
	}
	UIViewController *root = window.rootViewController;
	while (root.presentedViewController)
		root = root.presentedViewController;
	return root;
}

static void CDPresentError(NSString *message) {
	dispatch_async(dispatch_get_main_queue(), ^{
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:CDLoc(@"Oops", @"Oops")
									       message:message
									preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:CDLoc(@"Later", @"Later") style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:CDLoc(@"Restart", @"Respring") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
			CDEnqueueJob(@{ @"command": @"respring" });
		}]];
		[CDTopViewController() presentViewController:alert animated:YES completion:nil];
	});
}

static BOOL CDHandleUninstall(SBApplication *application, SBIcon *icon) {
	if (!application && icon)
		application = CDApplicationForIcon(icon);
	if (!application)
		return NO;

	NSString *bundleID = application.bundleIdentifier ?: CDBundleIDForIcon(icon);
	if (!CDShouldAllowUninstall(bundleID))
		return NO;

	NSString *owner = CDOwnerOfApplication(application);
	int pid = [application respondsToSelector:@selector(pid)] ? application.pid : 0;
	if (pid > 1)
		kill(pid, SIGKILL);

	if ([owner isEqualToString:@"AppStore"])
		return NO;

	CDHandlingUninstall = YES;
	if ([owner isEqualToString:@"Apple"] || [owner isEqualToString:@"Nobody"]) {
		CDHideApplication(bundleID, application.displayName ?: CDDisplayNameForIcon(icon));
	} else {
		CDEnqueueJob(@{
			@"command": @"uninstall",
			@"package": owner,
			@"pid": @(pid)
		});
	}
	CDRemoveIconFromModel(icon, bundleID);
	CDHandlingUninstall = NO;
	return YES;
}

static void CDLoadPrefs(void) {
	CFPreferencesAppSynchronize(kCDPrefsID);

	Boolean exists = false;
	Boolean value = CFPreferencesGetAppBooleanValue(CFSTR("isEnabled"), kCDPrefsID, &exists);
	isEnabled = exists ? (BOOL)value : YES;

	exists = false;
	value = CFPreferencesGetAppBooleanValue(CFSTR("ProtectCydia"), kCDPrefsID, &exists);
	protectPackageManagers = exists ? (BOOL)value : YES;

	exists = false;
	value = CFPreferencesGetAppBooleanValue(CFSTR("ProtectPangu"), kCDPrefsID, &exists);
	protectJailbreakApps = exists ? (BOOL)value : YES;

	exists = false;
	value = CFPreferencesGetAppBooleanValue(CFSTR("isAppleModificationEnabled"), kCDPrefsID, &exists);
	allowApple = exists ? (BOOL)value : YES;
}

%hook SBApplicationInfo

- (NSArray *)tags {
	NSMutableArray *tags = [NSMutableArray array];
	NSArray *original = %orig;
	if ([original isKindOfClass:[NSArray class]])
		[tags addObjectsFromArray:original];
	NSString *bundleID = nil;
	if ([self respondsToSelector:@selector(bundleIdentifier)])
		bundleID = [self bundleIdentifier];
	if (CDIsHidden(bundleID) && ![tags containsObject:@"hidden"])
		[tags addObject:@"hidden"];
	return tags;
}

- (BOOL)isHidden {
	NSString *bundleID = nil;
	if ([self respondsToSelector:@selector(bundleIdentifier)])
		bundleID = [self bundleIdentifier];
	if (CDIsHidden(bundleID))
		return YES;
	return %orig;
}

%end

%hook SBApplication

- (BOOL)isUninstallAllowed {
	NSString *bundleID = nil;
	if ([self respondsToSelector:@selector(bundleIdentifier)])
		bundleID = [self bundleIdentifier];
	if (CDShouldAllowUninstall(bundleID))
		return YES;
	return %orig;
}

%end

%hook SBIcon

- (BOOL)isUninstallSupported {
	NSString *bundleID = CDBundleIDForIcon(self);
	if (bundleID.length && CDShouldAllowUninstall(bundleID))
		return YES;
	return %orig;
}

- (BOOL)isUninstallAllowed {
	NSString *bundleID = CDBundleIDForIcon(self);
	if (bundleID.length && CDShouldAllowUninstall(bundleID))
		return YES;
	return %orig;
}

%end

%hook SBIconController

- (BOOL)isUninstallSupportedForIcon:(SBIcon *)icon {
	NSString *bundleID = CDBundleIDForIcon(icon);
	if (bundleID.length && CDShouldAllowUninstall(bundleID))
		return YES;
	return %orig;
}

%end

%group IconManagerHooks

%hook SBHIconManager

- (BOOL)isUninstallingSystemAppsRestricted {
	if (isEnabled)
		return NO;
	return %orig;
}

- (BOOL)iconAllowsUninstall:(SBIcon *)icon {
	NSString *bundleID = CDBundleIDForIcon(icon);
	if (bundleID.length && CDShouldAllowUninstall(bundleID))
		return YES;
	return %orig;
}

- (void)uninstallIcon:(SBIcon *)icon {
	if (!CDHandlingUninstall && CDHandleUninstall(CDApplicationForIcon(icon), icon))
		return;
	%orig;
}

- (void)uninstallIcon:(SBIcon *)icon animate:(BOOL)animate {
	if (!CDHandlingUninstall && CDHandleUninstall(CDApplicationForIcon(icon), icon))
		return;
	%orig;
}

- (void)uninstallIcon:(SBIcon *)icon animate:(BOOL)animate completion:(void (^)(void))completion {
	if (!CDHandlingUninstall && CDHandleUninstall(CDApplicationForIcon(icon), icon)) {
		if (completion)
			completion();
		return;
	}
	%orig;
}

%end

%hook SBHIconModel

- (BOOL)isIconVisible:(SBIcon *)icon {
	NSString *bundleID = CDBundleIDForIcon(icon);
	if (CDIsHidden(bundleID))
		return NO;
	return %orig;
}

%end

%end

%hook SBApplicationController

- (void)uninstallApplication:(SBApplication *)application {
	if (CDHandleUninstall(application, nil))
		return;
	%orig;
}

- (void)requestUninstallApplicationWithBundleIdentifier:(NSString *)bundleIdentifier options:(id)options completion:(id)completion {
	SBApplication *application = [self applicationWithBundleIdentifier:bundleIdentifier];
	if (application && CDHandleUninstall(application, nil)) {
		if (completion) {
			void (^done)(BOOL, NSError *) = (void (^)(BOOL, NSError *))completion;
			done(YES, nil);
		}
		return;
	}
	%orig;
}

%end

%group LSHooks

%hook LSApplicationProxy

- (BOOL)isDeletable {
	if (CDShouldAllowUninstall([self bundleIdentifier]))
		return YES;
	return %orig;
}

- (BOOL)isRestricted {
	if (CDShouldAllowUninstall([self bundleIdentifier]))
		return NO;
	return %orig;
}

%end

%end

static void CDPrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	CDLoadPrefs();
}

%ctor {
	@autoreleasepool {
		CDLoadPrefs();
		%init;
		if (%c(SBHIconManager))
			%init(IconManagerHooks);
		if (%c(LSApplicationProxy))
			%init(LSHooks);

		int token = 0;
		notify_register_dispatch("com.gymaxim.cydelete.done", &token, dispatch_get_main_queue(), ^(int t) {
			NSDictionary *result = [NSDictionary dictionaryWithContentsOfFile:[kCDQueueDirectory stringByAppendingPathComponent:@"result.plist"]];
			if (![result isKindOfClass:[NSDictionary class]])
				return;
			if ([result[@"command"] isEqualToString:@"uninstall"] && ![result[@"ok"] boolValue]) {
				CDPresentError(CDLoc(@"uninstall_failed", @"The package could not be uninstalled. The package manager may be busy. Respring to refresh icons."));
			}
		});

		CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
						NULL,
						CDPrefsChanged,
						kCDPrefsReload,
						NULL,
						CFNotificationSuspensionBehaviorCoalesce);
	}
}
