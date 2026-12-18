#ifndef TRAYHIDE_BRIDGE_H
#define TRAYHIDE_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Menu actions dispatched from native Cocoa menu -> Rust
enum {
    TRAYHIDE_ACT_TOGGLE           = 1,
    TRAYHIDE_ACT_SET_AUTOHIDE     = 2, // value = seconds (0 = manual, 5, 10, 30)
    TRAYHIDE_ACT_TOGGLE_START_HID = 3,
    TRAYHIDE_ACT_TOGGLE_LOGIN     = 4
};

// Callbacks implemented in Rust
extern void trayhide_rust_on_action(int32_t action, int32_t value);

// Functions implemented in Objective-C
extern void    trayhide_macos_init_and_run(int32_t initial_collapsed,
                                           int32_t start_collapsed,
                                           int32_t autohide_seconds,
                                           int32_t launch_at_login);
extern void    trayhide_macos_apply_state(int32_t is_collapsed,
                                          int32_t autohide_seconds,
                                          int32_t start_collapsed,
                                          int32_t launch_at_login);
extern int32_t trayhide_macos_set_launch_at_login(int32_t enabled);
extern int32_t trayhide_macos_is_launch_at_login_enabled(void);

#ifdef __cplusplus
}
#endif

#endif // TRAYHIDE_BRIDGE_H
