#import "CyDeleteRootListController.h"
#import <notify.h>
#include <spawn.h>

extern char **environ;

#define LocalizedString(key) [[self bundle] localizedStringForKey:key value:key table:nil]
#define kCDHiddenAppsPath @"/var/mobile/Library/Preferences/com.gymaxim.cydelete.hidden.plist"
#define kCDLegacyHiddenAppsPath @"/private/var/mobile/Library/Preferences/com.tonyciroussel.CydeleteHiddensApps.plist"
#define kCDQueueDirectory @"/var/mobile/Library/CyDelete"

@interface UIImage (Private)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@interface SRSwitchTableCell : PSSwitchTableCell
@end

@implementation SRSwitchTableCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier specifier:(PSSpecifier *)specifier {
	self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier];
	if (self)
		[(UISwitch *)[self control] setOnTintColor:[UIColor systemOrangeColor]];
	return self;
}

@end

static NSString *CDJBRoot(NSString *path) {
	static NSString *root;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		NSString *env = NSProcessInfo.processInfo.environment[@"JB_ROOT_PATH"];
		if (env.length > 0 && ![env isEqualToString:@"/"])
			root = env;
		else if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/usr/bin/dpkg"])
			root = @"/var/jb";
		else
			root = @"";
	});
	if (path.length == 0)
		return root ?: @"";
	if (![path hasPrefix:@"/"])
		path = [@"/" stringByAppendingString:path];
	return [root stringByAppendingString:path];
}

static void CDSpawn(NSString *path, NSArray<NSString *> *arguments) {
	if (path.length == 0 || ![[NSFileManager defaultManager] isExecutableFileAtPath:path])
		return;
	NSMutableArray<NSString *> *all = [NSMutableArray arrayWithObject:path];
	if (arguments.count)
		[all addObjectsFromArray:arguments];
	NSUInteger count = all.count;
	char **argv = calloc(count + 1, sizeof(char *));
	if (!argv)
		return;
	for (NSUInteger i = 0; i < count; i++)
		argv[i] = strdup(all[i].fileSystemRepresentation);
	pid_t pid = 0;
	posix_spawn(&pid, path.fileSystemRepresentation, NULL, NULL, argv, environ);
	for (NSUInteger i = 0; i < count; i++)
		free(argv[i]);
	free(argv);
}

static void CDEnqueue(NSDictionary *job) {
	[[NSFileManager defaultManager] createDirectoryAtPath:kCDQueueDirectory withIntermediateDirectories:YES attributes:nil error:nil];
	[job writeToFile:[kCDQueueDirectory stringByAppendingPathComponent:@"queue.plist"] atomically:YES];
	notify_post("com.gymaxim.cydelete.work");
	NSArray *helpers = @[
		CDJBRoot(@"/usr/libexec/cydelete/cydeletehelper"),
		@"/var/jb/usr/libexec/cydelete/cydeletehelper",
		@"/usr/libexec/cydelete/cydeletehelper"
	];
	for (NSString *path in helpers) {
		if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
			CDSpawn(path, @[ @"--once" ]);
			break;
		}
	}
}

@implementation CyDeleteTools

+ (NSArray<NSString *> *)applicationSearchRoots {
	return @[
		@"/Applications",
		@"/var/jb/Applications",
		CDJBRoot(@"/Applications")
	];
}

+ (UIImage *)iconForBundleID:(NSString *)bundleID {
	if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
		UIImage *systemIcon = [UIImage _applicationIconImageForBundleIdentifier:bundleID format:0 scale:UIScreen.mainScreen.scale];
		if (systemIcon)
			return [self roundedIcon:systemIcon];
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *root in [self applicationSearchRoots]) {
		NSArray *apps = [fm contentsOfDirectoryAtPath:root error:nil];
		for (NSString *app in apps) {
			NSString *infoPath = [[root stringByAppendingPathComponent:app] stringByAppendingPathComponent:@"Info.plist"];
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
			if (![info[@"CFBundleIdentifier"] isEqualToString:bundleID])
				continue;
			NSArray *iconFiles = info[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"];
			if (![iconFiles isKindOfClass:[NSArray class]] || iconFiles.count == 0)
				iconFiles = info[@"CFBundleIconFiles"];
			UIImage *icon = nil;
			for (NSString *iconName in iconFiles) {
				NSString *imagePath = [[root stringByAppendingPathComponent:app] stringByAppendingPathComponent:iconName];
				if (![imagePath.pathExtension.lowercaseString isEqualToString:@"png"])
					imagePath = [imagePath stringByAppendingString:@".png"];
				icon = [UIImage imageWithContentsOfFile:imagePath];
				if (icon)
					break;
			}
			if (icon)
				return [self roundedIcon:icon];
		}
	}
	return nil;
}

+ (UIImage *)roundedIcon:(UIImage *)icon {
	if (!icon)
		return nil;
	CGRect frame = CGRectMake(0, 0, icon.size.width, icon.size.height);
	UIGraphicsBeginImageContextWithOptions(icon.size, NO, icon.scale);
	[[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:icon.size.width * 0.225] addClip];
	[icon drawInRect:frame];
	UIImage *rounded = UIGraphicsGetImageFromCurrentImageContext();
	UIGraphicsEndImageContext();
	return rounded;
}

@end

@implementation CyDeleteUnHideController {
	NSMutableArray *_bundleIDs;
}

- (NSMutableDictionary *)hiddenApps {
	NSMutableDictionary *hidden = [NSMutableDictionary dictionaryWithContentsOfFile:kCDHiddenAppsPath];
	if (!hidden)
		hidden = [NSMutableDictionary dictionaryWithContentsOfFile:kCDLegacyHiddenAppsPath];
	return hidden ?: [NSMutableDictionary dictionary];
}

- (NSArray *)specifiers {
	if (_specifiers)
		return _specifiers;

	NSMutableArray *specifiers = [NSMutableArray array];
	NSDictionary *hiddenApps = [self hiddenApps];
	if (hiddenApps.count > 0) {
		PSSpecifier *group = [PSSpecifier groupSpecifierWithName:LocalizedString(@"Hidden apps")];
		[group setProperty:LocalizedString(@"Tap anywhere to unhide") forKey:@"footerText"];
		[specifiers addObject:group];

		NSArray *bundleIDs = hiddenApps.allKeys;
		for (NSString *bundleID in bundleIDs) {
			PSSpecifier *item = [PSSpecifier preferenceSpecifierNamed:hiddenApps[bundleID]
									  target:self
									     set:NULL
									     get:NULL
								      detail:Nil
									    cell:PSButtonCell
									    edit:Nil];
			item.identifier = bundleID;
			item->action = @selector(unhideSpecifier:);
			UIImage *icon = [CyDeleteTools iconForBundleID:bundleID];
			if (icon)
				[item setProperty:icon forKey:@"iconImage"];
			[specifiers addObject:item];
		}
	} else {
		PSSpecifier *group = [PSSpecifier groupSpecifierWithName:nil];
		[group setProperty:LocalizedString(@"Hide your useless application directly from the SpringBoard ! Hidden applications will be displayed here.") forKey:@"footerText"];
		[group setProperty:@"1" forKey:@"footerAlignment"];
		[specifiers addObject:group];
	}

	_specifiers = specifiers;
	return _specifiers;
}

- (void)unhideSpecifier:(PSSpecifier *)specifier {
	NSMutableDictionary *hidden = [self hiddenApps];
	[hidden removeObjectForKey:specifier.identifier];
	[hidden writeToFile:kCDHiddenAppsPath atomically:YES];
	[self removeSpecifier:specifier animated:YES];
}

@end

@implementation CyDeleteRootListController

- (NSArray *)specifiers {
	if (!_specifiers)
		_specifiers = [[self localizedSpecifiersWithSpecifiers:[self loadSpecifiersFromPlistName:@"Root" target:self]] mutableCopy];
	return _specifiers;
}

- (NSArray *)localizedSpecifiersWithSpecifiers:(NSArray *)specifiers {
	for (PSSpecifier *specifier in specifiers) {
		NSString *name = specifier.name;
		if (name)
			specifier.name = [[self bundle] localizedStringForKey:name value:name table:nil];
		NSString *footer = [specifier propertyForKey:@"footerText"];
		if (footer)
			[specifier setProperty:[[self bundle] localizedStringForKey:footer value:footer table:nil] forKey:@"footerText"];
		NSDictionary *titleDict = specifier.titleDictionary;
		if (titleDict) {
			NSMutableDictionary *titles = [NSMutableDictionary dictionary];
			for (NSString *key in titleDict)
				titles[key] = [[self bundle] localizedStringForKey:titleDict[key] value:titleDict[key] table:nil];
			specifier.titleDictionary = titles;
		}
	}
	return specifiers;
}

- (void)applylButtonTapped {
	CDEnqueue(@{ @"command": @"respring" });
}

- (void)viewSource {
	NSURL *url = [NSURL URLWithString:@"https://github.com/gymaxim/cydelete-iOS-18"];
	[[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)mail {
	if (![MFMailComposeViewController canSendMail]) {
		[self viewSource];
		return;
	}
	MFMailComposeViewController *mail = [[MFMailComposeViewController alloc] init];
	mail.mailComposeDelegate = self;
	[mail setSubject:@"CyDelete iOS 15-18"];
	[self presentViewController:mail animated:YES completion:nil];
}

- (void)mailComposeController:(MFMailComposeViewController *)controller didFinishWithResult:(MFMailComposeResult)result error:(NSError *)error {
	[self dismissViewControllerAnimated:YES completion:nil];
}

@end

@implementation CyDeleteTranslationController

- (NSArray *)specifiers {
	if (_specifiers)
		return _specifiers;

	NSMutableArray *specifiers = [NSMutableArray array];
	PSSpecifier *thanks = [PSSpecifier groupSpecifierWithName:nil];
	[thanks setProperty:LocalizedString(@"♥ A big THANKS to everyone ♥") forKey:@"footerText"];
	[thanks setProperty:@"1" forKey:@"footerAlignment"];
	[specifiers addObject:thanks];
	[specifiers addObject:[PSSpecifier groupSpecifierWithName:nil]];

	NSDictionary *translators = [self translators];
	for (NSString *name in translators) {
		PSSpecifier *item = [PSSpecifier preferenceSpecifierNamed:translators[name]
								  target:self
								     set:NULL
								     get:@selector(translatorName:)
							      detail:Nil
								    cell:PSTitleValueCell
								    edit:Nil];
		item.identifier = name;
		[specifiers addObject:item];
	}
	_specifiers = specifiers;
	return _specifiers;
}

- (id)translatorName:(PSSpecifier *)specifier {
	return specifier.identifier;
}

- (NSDictionary *)translators {
	return @{
		@"Sarah Mathan": @"English",
		@"Tony Ciroussel": @"Français",
		@"Mohammed Alteraiqi": @"العربية",
		@"Dani Winter": @"Nederlands",
		@"@ijapija00": @"Svenska",
		@"Natalie Meiki Wong": @"繁體中文",
		@"m3ftwz": @"Italiano",
		@"Manuel Antonio López": @"Español"
	};
}

@end
