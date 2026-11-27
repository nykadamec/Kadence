// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Kadence Core - C bridge between the SwiftUI app and the chiaki / RIFE engine.
//
// Everything visible here is plain C. Swift consumes this header through the
// Xcode bridging header, so no C++ types may leak across this boundary.

#ifndef KC_API_H
#define KC_API_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ */
/* Version and logging                                                 */
/* ------------------------------------------------------------------ */

const char *kc_version(void);
const char *kc_chiaki_version(void);

typedef enum kc_log_level {
    KC_LOG_DEBUG = 0,
    KC_LOG_VERBOSE = 1,
    KC_LOG_INFO = 2,
    KC_LOG_WARNING = 3,
    KC_LOG_ERROR = 4
} KCLogLevel;

typedef void (*KCLogCallback)(KCLogLevel level, const char *message, void *context);
void kc_set_log_callback(KCLogCallback callback, void *context);

/* ------------------------------------------------------------------ */
/* Console discovery                                                   */
/* ------------------------------------------------------------------ */

typedef struct kc_host {
    char address[64];        /* IPv4 dotted quad shown by chiaki */
    char duid[64];           /* console unique id, hex */
    char name[128];          /* user chosen console name */
    char rp_version[32];     /* Remote Play protocol version */
    char system_version[32]; /* console system software version */
    bool is_ps5;
    bool ready;              /* console is accepting connections */
} KCHost;

typedef void (*KCDiscoveryCallback)(const KCHost *hosts, int count, void *context);

/* Returns 0 on success. `callback` is invoked on a background thread. */
int kc_discovery_start(KCDiscoveryCallback callback, void *context);
void kc_discovery_stop(void);

/* ------------------------------------------------------------------ */
/* Registration (consoled PIN pairing)                                 */
/* ------------------------------------------------------------------ */

typedef struct kc_registration {
    uint8_t regist_key[16];
    uint8_t morning[16];
    uint8_t psn_account_id[8];
    uint8_t server_mac[6];
    char nickname[32];
    char address[64];
    bool is_ps5;
} KCRegistration;

typedef enum kc_regist_result {
    KC_REGIST_SUCCESS = 0,
    KC_REGIST_FAILED = 1,
    KC_REGIST_CANCELED = 2
} KCRegistResult;

typedef void (*KCRegistrationCallback)(KCRegistResult result,
                                       const KCRegistration *registration,
                                       const char *message,
                                       void *context);

/* `pin` is the 8 digit code shown on the console. */
int kc_regist_start(const char *address,
                    const char *duid,
                    bool is_ps5,
                    const char *psn_online_id,
                    const uint8_t *psn_account_id,
                    uint32_t pin,
                    KCRegistrationCallback callback,
                    void *context);
void kc_regist_cancel(void);

/* ------------------------------------------------------------------ */
/* Controller state                                                    */
/* ------------------------------------------------------------------ */

/* Bit values match ChiakiControllerButton. */
typedef enum kc_button {
    KC_BUTTON_L1 = 0,
    KC_BUTTON_L2 = 1,
    KC_BUTTON_L3 = 2,
    KC_BUTTON_R1 = 3,
    KC_BUTTON_R2 = 4,
    KC_BUTTON_R3 = 5,
    KC_BUTTON_CROSS = 6,
    KC_BUTTON_SQUARE = 7,
    KC_BUTTON_CIRCLE = 8,
    KC_BUTTON_TRIANGLE = 9,
    KC_BUTTON_SHARE = 10,
    KC_BUTTON_OPTIONS = 11,
    KC_BUTTON_PS = 12,
    KC_BUTTON_TOUCHPAD = 13,
    KC_BUTTON_DPAD_UP = 14,
    KC_BUTTON_DPAD_DOWN = 15,
    KC_BUTTON_DPAD_LEFT = 16,
    KC_BUTTON_DPAD_RIGHT = 17
} KCButton;

typedef struct kc_controller_state {
    uint32_t buttons;    /* bitmask of (1u << KCButton) */
    float left_x;        /* -1..1 */
    float left_y;
    float right_x;
    float right_y;
    uint8_t l2;          /* 0..255 */
    uint8_t r2;
    bool touch_active;
    uint16_t touch_x;    /* 0..1920 */
    uint16_t touch_y;    /* 0..1070 */
} KCControllerState;

int kc_controller_send(const KCControllerState *state);

/* ------------------------------------------------------------------ */
/* Streaming session                                                   */
/* ------------------------------------------------------------------ */

typedef struct kc_video_frame {
    void *pixel_buffer;    /* CVPixelBufferRef, valid only during the callback */
    int width;
    int height;
    bool interpolated;     /* true for an RIFE generated frame */
    double presentation_time; /* seconds on the steady clock */
} KCVideoFrame;

typedef void (*KCVideoCallback)(const KCVideoFrame *frame, void *context);
typedef void (*KCAudioCallback)(const int16_t *samples, int count, int channels, int rate, void *context);

typedef enum kc_session_event {
    KC_EVENT_CONNECTED = 0,
    KC_EVENT_DISCONNECTED = 1,
    KC_EVENT_QUIT = 2,
    KC_EVENT_ERROR = 3,
    KC_EVENT_LOGIN_PIN_REQUEST = 4,
    KC_EVENT_RUMBLE = 5
} KCSessionEvent;

typedef void (*KCSessionEventCallback)(KCSessionEvent event, int code, const char *message, void *context);

typedef struct kc_session_config {
    const char *address;
    const KCRegistration *registration;

    int video_width;   /* 1920 for 1080p */
    int video_height;  /* 1080 */
    int fps;           /* 30 or 60 from the console */
    int bitrate;

    bool framegen_enabled;
    int framegen_target_fps;   /* 60 or 120 */
    int flow_divisor;          /* 1..4 */
    bool protect_static;
    const char *model_dir;     /* directory with flownet.bin / flownet.param */
} KCSessionConfig;

/* Returns 0 on success. Callbacks fire on chiaki / VideoToolbox threads. */
int kc_session_start(const KCSessionConfig *config,
                     KCSessionEventCallback event_cb,
                     KCVideoCallback video_cb,
                     KCAudioCallback audio_cb,
                     void *context);
void kc_session_stop(void);
bool kc_session_is_running(void);

/* Ask the console for a keyframe (useful after a renderer restart). */
int kc_session_request_idr(void);

/* RIFE model helpers. */
bool kc_framegen_available(void);
int kc_framegen_check_model(const char *model_dir, char *error, size_t error_size);

#ifdef __cplusplus
}
#endif

#endif /* KC_API_H */
