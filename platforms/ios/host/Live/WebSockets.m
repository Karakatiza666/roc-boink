/* WebSocket over NSURLSession, which checks the certificates as the system does. The Kotlin twin is
 * platforms/android/host/sockets/on/WebSockets.kt. All of it runs on the main thread. */
#import <Foundation/Foundation.h>
#include <errno.h>
#include "boink_engine.h"
#include "WebSockets.h"

/* The time for the connection and its handshake. */
static const NSTimeInterval OPEN_SECONDS = 15;
/* How long a close waits for what is still to be sent and for the other end. */
static const int64_t CLOSE_SECONDS = 5;
static const uint64_t CLEAN = 65536;

static void (*tell)(uint32_t, uint32_t, uint64_t, const uint8_t *, size_t);

@interface BoinkSocket : NSObject <NSURLSessionWebSocketDelegate>
@end

static NSMutableDictionary<NSNumber *, BoinkSocket *> *sockets;

@implementation BoinkSocket {
	uint32_t _id;
	NSURLSession *_session;
	NSURLSessionWebSocketTask *_task;
	BOOL _opened, _receiving, _over, _clean;
	/* The messages that are not sent yet. */
	NSUInteger _unsent;
	/* The close of this end, 0 none. */
	NSInteger _closing;
	NSData *_reason;
	NSInteger _code;
	NSData *_said;
}

- (instancetype)initWithId:(uint32_t)ident {
	if ((self = [super init])) _id = ident;
	return self;
}

- (void)event:(uint32_t)what num:(uint64_t)num data:(NSData *)data {
	if (sockets[@(_id)] != self) return;
	tell(_id, what, num, data.bytes, data.length);
}

- (void)failed:(NSString *)why {
	[self event:BOINK_SOCKET_FAILED num:0 data:[why dataUsingEncoding:NSUTF8StringEncoding]];
	[self forget];
}

- (void)forget {
	if (sockets[@(_id)] == self) [sockets removeObjectForKey:@(_id)];
	[_session invalidateAndCancel];
}

/* `request`: the text of BOINK_SOCKET_OPEN. */
- (void)open:(NSString *)request max:(uint64_t)max {
	NSArray<NSString *> *lines = [request componentsSeparatedByString:@"\n"];
	NSURL *url = [NSURL URLWithString:lines[0]];
	NSString *scheme = url.scheme.lowercaseString;
	if (!url.host.length || !([scheme isEqual:@"ws"] || [scheme isEqual:@"wss"])) {
		NSString *why = [@"not a ws(s) URL: " stringByAppendingString:lines[0]];
		dispatch_async(dispatch_get_main_queue(), ^{ [self failed:why]; });
		return;
	}
	NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:url];
	ask.timeoutInterval = OPEN_SECONDS;
	for (NSUInteger k = 2; k < lines.count; k++) {
		NSRange tab = [lines[k] rangeOfString:@"\t"];
		if (tab.location != NSNotFound) [ask addValue:[lines[k] substringFromIndex:tab.location + 1] forHTTPHeaderField:[lines[k] substringToIndex:tab.location]];
	}
	if (lines.count > 1 && lines[1].length) [ask setValue:[lines[1] stringByReplacingOccurrencesOfString:@"," withString:@", "] forHTTPHeaderField:@"Sec-WebSocket-Protocol"];
	NSURLSessionConfiguration *how = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	_session = [NSURLSession sessionWithConfiguration:how delegate:self delegateQueue:NSOperationQueue.mainQueue];
	_task = [_session webSocketTaskWithRequest:ask];
	_task.maximumMessageSize = (NSInteger)MIN(max, (uint64_t)INT32_MAX);
	[_task resume];
}

- (void)send:(NSURLSessionWebSocketMessage *)message size:(uint64_t)size {
	if (_closing) return;
	_unsent++;
	[_task sendMessage:message completionHandler:^(NSError *error) {
		self->_unsent--;
		if (!error) [self event:BOINK_SOCKET_SENT num:size data:nil];
		[self closeWhenSent];
	}];
}

- (void)close:(NSInteger)code reason:(NSData *)reason {
	if (_closing) return;
	_closing = code;
	_reason = reason;
	if (!_opened) return [_task cancel];
	[self closeWhenSent];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, CLOSE_SECONDS * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self->_task cancel]; });
}

/* A close cancels the messages that wait, so it goes after them. */
- (void)closeWhenSent {
	if (_closing && _unsent == 0 && !_over) [_task cancelWithCloseCode:(NSURLSessionWebSocketCloseCode)_closing reason:_reason];
}

- (void)receive {
	_receiving = YES;
	[_task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
		if (message.type == NSURLSessionWebSocketMessageTypeString && message.string) {
			[self event:BOINK_SOCKET_GOT_TEXT num:0 data:[message.string dataUsingEncoding:NSUTF8StringEncoding]];
		} else if (message.data) {
			[self event:BOINK_SOCKET_GOT_BINARY num:0 data:message.data];
		}
		if (message && !error) return [self receive];
		self->_receiving = NO;
		if (!self->_code && [error.domain isEqual:NSPOSIXErrorDomain] && error.code == EMSGSIZE) {
			self->_code = 1009;
			[self->_task cancel];
		}
		[self ended];
	}];
}

/* The end is told after the last message. */
- (void)ended {
	if (!_over || _receiving) return;
	[self event:BOINK_SOCKET_CLOSED num:(uint64_t)(_code ?: 1006) | (_clean ? CLEAN : 0) data:_said];
	[self forget];
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task didOpenWithProtocol:(NSString *)protocol {
	_opened = YES;
	[self event:BOINK_SOCKET_OPENED num:0 data:[protocol dataUsingEncoding:NSUTF8StringEncoding]];
	[self receive];
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
	_code = code;
	_said = reason;
	_clean = YES;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
	_over = YES;
	if (!_opened) return [self failed:error.localizedDescription ?: @"connect failed"];
	[self ended];
}
@end

static void ask(uint32_t ident, uint32_t what, uint64_t num, const uint8_t *bytes, size_t len) {
	NSData *data = [NSData dataWithBytes:bytes length:len];
	NSString *(^text)(void) = ^{ return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""; };
	BoinkSocket *socket = sockets[@(ident)];
	switch (what) {
		case BOINK_SOCKET_OPEN:
			socket = [[BoinkSocket alloc] initWithId:ident];
			sockets[@(ident)] = socket;
			[socket open:text() max:num];
			break;
		case BOINK_SOCKET_TEXT:
			[socket send:[[NSURLSessionWebSocketMessage alloc] initWithString:text()] size:len];
			break;
		case BOINK_SOCKET_BINARY:
			[socket send:[[NSURLSessionWebSocketMessage alloc] initWithData:data] size:len];
			break;
		case BOINK_SOCKET_DROP:
			/* Its session holds it until the close is done. */
			[sockets removeObjectForKey:@(ident)];
			[socket close:(NSInteger)num reason:data];
			break;
		case BOINK_SOCKET_CLOSE:
			[socket close:(NSInteger)num reason:data];
			break;
	}
}

static void listen_(void (*event)(uint32_t, uint32_t, uint64_t, const uint8_t *, size_t)) {
	tell = event;
	sockets = [NSMutableDictionary new];
	boink_engine_sockets(ask);
}

static const struct boink_web_sockets table = { listen_, boink_engine_socket };
const struct boink_web_sockets *const boink_host_web_sockets = &table;
