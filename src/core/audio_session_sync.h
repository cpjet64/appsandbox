#pragma once

/* Private synchronization for audio_session.c. A zero timeout waits for a state change. */
#ifdef _WIN32
#include <winsock2.h>
#include <windows.h>
#include <objbase.h>
static SRWLOCK lock = SRWLOCK_INIT;
static CONDITION_VARIABLE mic_changed = CONDITION_VARIABLE_INIT;
#define enter() AcquireSRWLockExclusive(&lock)
#define leave() ReleaseSRWLockExclusive(&lock)
#define wake() WakeAllConditionVariable(&mic_changed)
#define now_ms() GetTickCount64()
static void mic_wait(unsigned timeout_ms)
{
    SleepConditionVariableSRW(&mic_changed, &lock, timeout_ms ? timeout_ms : INFINITE, 0);
}
#else
#include <sys/socket.h>
#include <sys/time.h>
#include <pthread.h>
#include <unistd.h>
#include <time.h>
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t mic_changed = PTHREAD_COND_INITIALIZER;
#define enter() pthread_mutex_lock(&lock)
#define leave() pthread_mutex_unlock(&lock)
#define wake() pthread_cond_broadcast(&mic_changed)
#define now_ms() (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000)
static void mic_wait(unsigned timeout_ms)
{
    if (!timeout_ms) {
        pthread_cond_wait(&mic_changed, &lock);
        return;
    }
    struct timespec delay = {timeout_ms / 1000, (long)(timeout_ms % 1000) * 1000000};
    pthread_cond_timedwait_relative_np(&mic_changed, &lock, &delay);
}
#endif
