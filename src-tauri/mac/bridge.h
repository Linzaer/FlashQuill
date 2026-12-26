#pragma once
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>


enum { Idle, Held, Latched, Finishing, Overloaded };
enum { Query, Down, Up, MenuAction, Stop, Cancel, Chord };
enum { Stale, Discard, Insert, CopyOnly };
extern uint64_t session_id(void);
extern void session_live(uint64_t uid);
extern uint8_t session_event(uint8_t event, uint64_t millis);
extern bool session_audio(uint64_t uid, const float *samples, size_t n);
extern uint8_t session_claim(uint64_t uid, bool protect, bool same, bool nonempty);
extern void session_release(void);

void hudStart(void);
void hudUpdate(double level, double elapsed, BOOL latched);
void hudMessage(NSString *message, double duration);
void hudHide(void);
void hudMicrophone(NSString *notice);
void handleAction(uint8_t action);
void prepareBrowser(NSRunningApplication *app);
void targetStart(void);
void targetStopClick(void);
void targetStopShortcut(void);
void targetFinishing(void);
BOOL checkPermission(BOOL prompt);
void targetClear(void);
void targetChanged(void);
void targetActivated(pid_t active);
void targetLive(uint64_t uid);
void targetPartial(NSString *text);
void targetPreview(NSString *text, NSUInteger committed);
BOOL targetCancel(void);
void deliver(uint64_t uid, NSString *text);
void copyPending(NSString *text);
void pendingChanged(NSString *text);
BOOL checkDelivery(uint64_t uid, NSString *text, BOOL insert);

// Isolated --self-test hooks. Never access the active editor.
NSUInteger checkRevision(NSString *previous, NSString *next);
void hudTestStart(void);
