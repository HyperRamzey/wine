#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16
#define NUM_ITERATIONS 1000

struct barrier {
    SRWLOCK locks[2];
    volatile LONG active;
    volatile LONG done_count;
    volatile LONG stop;
};

struct thread_arg {
    struct barrier *b;
    int id;
};

unsigned __stdcall worker(void *p) {
    struct thread_arg *arg = (struct thread_arg *)p;
    struct barrier *b = arg->b;

    while (!b->stop) {
        int slot = b->active;
        AcquireSRWLockShared(&b->locks[slot]);
        ReleaseSRWLockShared(&b->locks[slot]);

        // simulate small task
        InterlockedIncrement(&b->done_count);

        // wait for next cycle
        while (b->active == slot && !b->stop) {
            YieldProcessor();
        }
    }
    return 0;
}

int main() {
    struct barrier b;
    InitializeSRWLock(&b.locks[0]);
    InitializeSRWLock(&b.locks[1]);
    b.active = 0;
    b.done_count = 0;
    b.stop = 0;

    // Initially lock active slot exclusive so workers wait
    AcquireSRWLockExclusive(&b.locks[0]);

    HANDLE threads[NUM_THREADS];
    struct thread_arg args[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        args[i].b = &b;
        args[i].id = i;
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &args[i], 0, NULL);
    }

    Sleep(50); // let workers enter AcquireSRWLockShared

    printf("Starting iterations...\n");
    for (int iter = 0; iter < NUM_ITERATIONS; iter++) {
        int old_slot = b.active;
        int new_slot = 1 - old_slot;

        // Acquire new slot exclusive
        AcquireSRWLockExclusive(&b.locks[new_slot]);

        // Switch active slot
        b.active = new_slot;

        // Release old slot exclusive, allowing workers to proceed
        ReleaseSRWLockExclusive(&b.locks[old_slot]);

        // Wait for workers to finish
        int expected = (iter + 1) * NUM_THREADS;
        int spins = 0;
        while (b.done_count < expected) {
            Sleep(1);
            if (++spins > 2000) {
                printf("DEADLOCK at iter %d! done_count=%ld, expected=%d, active=%d\n",
                       iter, b.done_count, expected, b.active);
                printf("Lock 0: 0x%08x, Lock 1: 0x%08x\n",
                       *(int*)&b.locks[0], *(int*)&b.locks[1]);
                ExitProcess(1);
            }
        }
    }

    printf("SUCCESS! Completed %d iterations without deadlock.\n", NUM_ITERATIONS);
    b.stop = 1;
    ReleaseSRWLockExclusive(&b.locks[b.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
