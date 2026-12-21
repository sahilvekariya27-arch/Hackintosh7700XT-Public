// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// xcrun clang -O2 -fblocks tests/plugin/test_compositor_queue.c -o /tmp/test_compositor_queue
#include "../../src/metal-plugin/nvmtl_compositor_queue.h"
#include <assert.h>
#include <pthread/qos.h>
#include <stdio.h>

// Exercise the actual two dispatch hops, without attaching to WindowServer.
static void check_submit(qos_class_t from) {
    dispatch_queue_attr_t attr = nvmtl_compositor_serial_attr("WindowServer");
    dispatch_queue_t worker = dispatch_queue_create("test.execution", attr);
    dispatch_queue_t order = dispatch_queue_create("test.order", attr);
    dispatch_queue_t target = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    assert(dispatch_queue_get_qos_class(worker, NULL) == QOS_CLASS_USER_INTERACTIVE);
    assert(dispatch_queue_get_qos_class(order, NULL) == QOS_CLASS_USER_INTERACTIVE);
    __block int next = 0;
    dispatch_async(dispatch_get_global_queue(from, 0), ^{
        dispatch_async(worker, ^{
            assert(qos_class_self() == QOS_CLASS_USER_INTERACTIVE);
            for (int i = 0; i < 128; ++i) {
                dispatch_async(order, ^{
                    dispatch_sync(target, ^{
                        assert(qos_class_self() == QOS_CLASS_USER_INTERACTIVE);
                        assert(next == i);
                        ++next;
                    });
                });
            }
            dispatch_async(order, ^{ dispatch_semaphore_signal(done); });
        });
    });
    long rc = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    assert(rc == 0 && next == 128);
    dispatch_release(done);
    dispatch_release(order);
    dispatch_release(worker);
}

int main(void) {
    assert(nvmtl_compositor_serial_attr(NULL) == DISPATCH_QUEUE_SERIAL);
    assert(nvmtl_compositor_serial_attr("Dock") == DISPATCH_QUEUE_SERIAL);
    assert(nvmtl_compositor_serial_attr("WindowServerTest") == DISPATCH_QUEUE_SERIAL);
    check_submit(QOS_CLASS_UTILITY);
    check_submit(QOS_CLASS_USER_INITIATED);
    check_submit(QOS_CLASS_USER_INTERACTIVE);
    puts("PASS compositor priority and 384 ordered callbacks, ordinary app queues unchanged");
}
