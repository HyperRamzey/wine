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

    printf("[worker %d] started\n", ti->id);
    while (!pool->stop) {
        InterlockedAnd(&pool->mask, ~bit);

        int slot = pool->active;
        printf("[worker %d] waiting on slot %d (lock val=0x%08x)\n", ti->id, slot, *(int*)&pool->locks[slot]);
        AcquireSRWLockShared(&pool->locks[slot]);
        printf("[worker %d] acquired shared on slot %d\n", ti->id, slot);
        ReleaseSRWLockShared(&pool->locks[slot]);
        printf("[worker %d] released shared on slot %d\n", ti->id, slot);

        InterlockedOr(&pool->mask, bit);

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

    printf("Locking slot 0 exclusive...\n");
    AcquireSRWLockExclusive(&p.locks[0]);
    printf("Slot 0 locked exclusive (val=0x%08x)\n", *(int*)&p.locks[0]);

    HANDLE threads[NUM_THREADS];
    struct thread_info ti[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        ti[i].p = &p;
        ti[i].id = i;
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &ti[i], 0, NULL);
    }

    Sleep(100); // let workers start and block on slot 0

    printf("\n=== Dispatcher starting iter 0 ===\n");
    int old_slot = p.active;
    int new_slot = 1 - old_slot;

    printf("Acquiring slot %d exclusive...\n", new_slot);
    AcquireSRWLockExclusive(&p.locks[new_slot]);
    printf("Slot %d acquired exclusive (val=0x%08x)\n", new_slot, *(int*)&p.locks[new_slot]);

    p.active = new_slot;
    printf("Active switched to %d\n", new_slot);

    printf("Releasing slot %d exclusive (current val=0x%08x)...\n", old_slot, *(int*)&p.locks[old_slot]);
    ReleaseSRWLockExclusive(&p.locks[old_slot]);
    printf("Slot %d released exclusive (new val=0x%08x)\n", old_slot, *(int*)&p.locks[old_slot]);

    printf("Waiting for workers...\n");
    for (int s = 0; s < 10; s++) {
        Sleep(50);
        printf("mask=0x%08lx, Lock 0=0x%08x, Lock 1=0x%08x\n", p.mask, *(int*)&p.locks[0], *(int*)&p.locks[1]);
        if ((p.mask & 0xFFFF) == 0xFFFF) break;
    }

    p.stop = 1;
    ReleaseSRWLockExclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 1000);
    return 0;
}
