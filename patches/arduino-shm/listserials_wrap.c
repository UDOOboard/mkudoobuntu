/*
 * listserials_wrap.c - JNI wrapper for Arduino IDE 1.8.19 liblistSerialsj.so
 * Appends /dev/ttyMCC to Tools -> Port so the built-in Serial Monitor sees it.
 */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef const void *const *JNIEnv;
typedef void *jobject;
typedef void *jclass;
typedef void *jstring;
typedef void *jobjectArray;
typedef int32_t jsize;
typedef uint8_t jboolean;

#define JNI_FN(env, idx, ret, ...) (((ret (*)(JNIEnv *, ##__VA_ARGS__))((*(env))[idx])))

static void *orig_handle = NULL;

static void ensure_orig(void) {
    if (!orig_handle) {
        orig_handle = dlopen("/opt/arduino-1.8.19/lib/liblistSerialsj.so.orig", RTLD_LAZY);
    }
}

jstring Java_processing_app_Platform_resolveDeviceAttachedToNative(JNIEnv *env, jobject obj, jstring serial) {
    ensure_orig();
    if (serial) {
        const char *s = JNI_FN(env, 169, const char *, jstring, jboolean *)(env, serial, NULL);
        if (s && strcmp(s, "/dev/ttyMCC") == 0) {
            JNI_FN(env, 170, void, jstring, const char *)(env, serial, s);
            return JNI_FN(env, 167, jstring, const char *)(env, "0x0000_0x0000__UDOO Neo M4");
        }
        if (s) {
            JNI_FN(env, 170, void, jstring, const char *)(env, serial, s);
        }
    }
    if (orig_handle) {
        jstring (*orig_fn)(JNIEnv *, jobject, jstring) =
            dlsym(orig_handle, "Java_processing_app_Platform_resolveDeviceAttachedToNative");
        if (orig_fn) return orig_fn(env, obj, serial);
    }
    return NULL;
}

jobjectArray Java_processing_app_Platform_listSerialsNative(JNIEnv *env, jobject obj) {
    ensure_orig();
    jobjectArray orig_arr = NULL;
    jsize n = 0;

    if (orig_handle) {
        jobjectArray (*orig_fn)(JNIEnv *, jobject) =
            dlsym(orig_handle, "Java_processing_app_Platform_listSerialsNative");
        if (orig_fn) {
            orig_arr = orig_fn(env, obj);
            if (orig_arr) {
                n = JNI_FN(env, 171, jsize, jobjectArray)(env, orig_arr);
            }
        }
    }

    if (access("/dev/ttyMCC", F_OK) != 0) {
        return orig_arr;
    }

    jclass str_cls = JNI_FN(env, 6, jclass, const char *)(env, "java/lang/String");
    if (!str_cls) return orig_arr;

    jobjectArray out = JNI_FN(env, 172, jobjectArray, jsize, jclass, jobject)(env, n + 1, str_cls, NULL);
    if (!out) return orig_arr;

    for (jsize i = 0; i < n; i++) {
        jobject elem = JNI_FN(env, 173, jobject, jobjectArray, jsize)(env, orig_arr, i);
        JNI_FN(env, 174, void, jobjectArray, jsize, jobject)(env, out, i, elem);
    }

    jstring mcc = JNI_FN(env, 167, jstring, const char *)(env, "/dev/ttyMCC_0000_0000");
    JNI_FN(env, 174, void, jobjectArray, jsize, jobject)(env, out, n, mcc);
    return out;
}
