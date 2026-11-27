#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16

struct pool {
    volatile LONG active;
    volatile LONG mask;
    volatile LONG stop;
    SRWLOCK locks[2];
};

struct thread_info {
    struct pool *p;
    int id;
};

unsigned __stdcall worker(void *p) {
    struct thread_info *ti = (struct thread_info *)p;
    struct pool *pool = ti->p;
    LONG bit = 1 << ti->id;

    while (!pool->stop) {
        // clear bit in mask
        InterlockedAnd(&pool->mask, ~bit);

        int slot = pool->active;
        AcquireSRWLockShared(&pool->locks[slot]);
        ReleaseSRWLockShared(&pool->locks[slot]);

        // set bit in mask
        InterlockedOr(&pool->mask, bit);

        // check if terminating
        if (pool->stop) break;
    }
    return 0;
}

int main() {
    struct pool p;
    p.active = 0;
    p.mask = 0;
    p.stop = 0;
    InitializeSRWLock(&p.locks[0]);
    InitializeSRWLock(&p.locks[1]);

    // Lock slot 0 exclusive initially
    AcquireSRWLockExclusive(&p.locks[0]);

    HANDLE threads[NUM_THREADS];
    struct thread_info ti[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        ti[i].p = &p;
        ti[i].id = i;
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &ti[i], 0, NULL);
    }

    Sleep(50); // let workers start and block on slot 0

    printf("Starting dispatcher loop...\n");
    for (int iter = 0; iter < 10000; iter++) {
        int old_slot = p.active;
        int new_slot = 1 - old_slot;

        // Acquire new slot exclusive
        AcquireSRWLockExclusive(&p.locks[new_slot]);

        p.active = new_slot;

        // Release old slot exclusive
        ReleaseSRWLockExclusive(&p.locks[old_slot]);

        // Wait for all workers to set their bit in mask
        int spins = 0;
        while ((p.mask & 0xFFFF) != 0xFFFF) {
            YieldProcessor();
            if (++spins > 5000000) {
                printf("STUCK at iter %d! mask=0x%08lx (missing: 0x%08lx)\n",
                       iter, p.mask, (~p.mask) & 0xFFFF);
                printf("Lock 0: 0x%08x, Lock 1: 0x%08x\n",
                       *(int*)&p.locks[0], *(int*)&p.locks[1]);
                ExitProcess(1);
            }
        }
    }

    printf("SUCCESS! 10000 iterations completed!\n");
    p.stop = 1;
    ReleaseSRWLockExclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
