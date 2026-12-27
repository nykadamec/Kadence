// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#ifndef CHIAKI_CONGESTIONCONTROL_H
#define CHIAKI_CONGESTIONCONTROL_H

#include "takion.h"
#include "thread.h"
#include "packetstats.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct chiaki_congestion_control_t
{
	ChiakiTakion *takion;
	ChiakiPacketStats *stats;
	ChiakiThread thread;
	ChiakiBoolPredCond stop_cond;
	double packet_loss;
	double packet_loss_ema;
	double packet_loss_max;
	uint32_t consecutive_loss_windows;
} ChiakiCongestionControl;

CHIAKI_EXPORT ChiakiErrorCode chiaki_congestion_control_start(ChiakiCongestionControl *control, ChiakiTakion *takion, ChiakiPacketStats *stats, double packet_loss_max);

/**
 * Turn one measured window of packet counters into the counters that get reported to the remote.
 *
 * The Congestion Shield smooths isolated loss spikes so the console does not crush the bitrate
 * over a single 200 ms of Wi-Fi jitter. It never reports less loss than was measured: a loss-free
 * window is always reported as fully received.
 *
 * @param consecutive_loss_windows number of consecutive windows (including this one) with raw loss > 0.5%
 * @param packet_loss_ema running EMA of the raw loss (updated in place)
 */
CHIAKI_EXPORT void chiaki_congestion_control_filter_window(uint64_t received, uint64_t lost,
		double packet_loss_max, uint32_t consecutive_loss_windows, double *packet_loss_ema,
		uint64_t *received_out, uint64_t *lost_out);

/**
 * Stop control and join the thread
 */
CHIAKI_EXPORT ChiakiErrorCode chiaki_congestion_control_stop(ChiakiCongestionControl *control);

#ifdef __cplusplus
}
#endif

#endif // CHIAKI_CONGESTIONCONTROL_H
