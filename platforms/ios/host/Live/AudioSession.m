#import <AVFAudio/AVFAudio.h>
#import <Foundation/Foundation.h>
#include "AudioSession.h"

static const char *reason(NSError *error) {
	static char text[256];
	strlcpy(text, (error.localizedDescription ?: @"no reason").UTF8String, sizeof text);
	return text;
}

static void watch(void (*interrupted)(int), void (*reset)(void)) {
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	/* There is one session, so its notifications are those of any object. Probe.swift posts them with none. */
	[center addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
		interrupted(type.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan);
	}];
	[center addObserverForName:AVAudioSessionMediaServicesWereResetNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		reset();
	}];
}

static const char *start(void) {
	AVAudioSession *session = AVAudioSession.sharedInstance;
	NSError *error = nil;
	if (![session setCategory:AVAudioSessionCategorySoloAmbient error:&error] || ![session setActive:YES error:&error]) return reason(error);
	return NULL;
}

static const char *end(void) {
	NSError *error = nil;
	if (![AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error]) return reason(error);
	return NULL;
}

static const struct boink_audio_session table = { watch, start, end };
const struct boink_audio_session *const boink_host_audio_session = &table;
