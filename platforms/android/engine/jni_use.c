/* The names that `platforms/android/apk.sh link` gives for an app that opens a WebSocket, for the JVM tests. */
void boink_jni_sockets(void *env, void *cls);
void boink_use_sockets(void *env, void *cls) { boink_jni_sockets(env, cls); }
