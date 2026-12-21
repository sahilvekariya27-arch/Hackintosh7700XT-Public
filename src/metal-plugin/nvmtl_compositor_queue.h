// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once

#include <dispatch/dispatch.h>
#include <string.h>

// WindowServer waits on the execution worker and on the serial handler
// queue before it can present. A plain dispatch_async can drop an
// interactive submission to user-initiated, or leave the whole pump at
// the priority of the first submitter. Match nvmtl.ahead and nvmtl.present
// for the compositor only. Keep the caller's completion target intact.
static inline dispatch_queue_attr_t nvmtl_compositor_serial_attr(const char *process) {
    if (process && !strcmp(process, "WindowServer"))
        return dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    return DISPATCH_QUEUE_SERIAL;
}
