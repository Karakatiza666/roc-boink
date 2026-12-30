/* The audio session of the system. scripts/ios.sh link compiles AudioSession.m only into an app that calls `Audio.open!`,
 * so no other app is linked with AVFAudio. */
struct boink_audio_session {
	/* Once, before the others: `interrupted` gets 1 at the start and 0 at the end of an interruption, as for a phone call. `reset`:
	 * the system started its audio service again, so each audio object is dead. Both run on the main thread. */
	void (*watch)(void (*interrupted)(int began), void (*reset)(void));
	/* The sound of a game: the mute switch and the lock stop it, and other apps are silent. NULL, or the reason why it is refused,
	 * until the next call. */
	const char *(*start)(void);
	/* Other apps may play again. The result is as that of `start`. */
	const char *(*end)(void);
};

/* NULL in an app without `Audio.open!` (Libraries.c). */
extern const struct boink_audio_session *const boink_host_audio_session;
