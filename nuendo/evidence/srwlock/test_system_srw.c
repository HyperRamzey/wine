#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16
#define NUM_CYCLES 2000

struct pool {
    SRWLOCK locks[2];
    volatile LONG active;
    volatile LONG cycle_count;
    volatile LONG stop;
};

unsigned __stdcall worker(void *arg) {
    struct pool *p = (struct pool *)arg;

    while (!p->stop) {
        int slot = p->active;
        AcquireSRWLockShared(&p->locks[slot]);
        ReleaseSRWLockShared(&p->locks[slot]);

        InterlockedIncrement(&p->cycle_count);

        while (p->active == slot && !p->stop) {
            YieldProcessor();
        }
    }
    return 0;
}

int main() {
    struct pool p;
    memset(&p, 0, sizeof(p));

    InitializeSRWLock(&p.locks[0]);
    InitializeSRWLock(&p.locks[1]);

    // Lock slot 0 exclusive initially
    AcquireSRWLockExclusive(&p.locks[0]);

    HANDLE threads[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &p, 0, NULL);
    }

    Sleep(50); // let workers queue up

    printf("Starting system SRW lock barrier test (%d threads, %d cycles)...\n", NUM_THREADS, NUM_CYCLES);

    for (int iter = 0; iter < NUM_CYCLES; iter++) {
        int old_slot = p.active;
        int new_slot = 1 - old_slot;

        AcquireSRWLockExclusive(&p.locks[new_slot]);
        p.active = new_slot;
        ReleaseSRWLockExclusive(&p.locks[old_slot]);

        LONG expected = (iter + 1) * NUM_THREADS;
        int spins = 0;
        while (p.cycle_count < expected) {
            Sleep(1);
            if (++spins > 3000) {
                printf("TIMEOUT at iter %d! cycle_count=%ld, expected=%ld\n", iter, p.cycle_count, expected);
                ExitProcess(1);
            }
        }

        if (iter % 500 == 0) {
            printf("Cycle %d OK...\n", iter);
        }
    }

    printf("SUCCESS! %d cycles completed with system SRW locks!\n", NUM_CYCLES);
    p.stop = 1;
    ReleaseSRWLockExclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
