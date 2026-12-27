// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include <chiaki/congestioncontrol.h>

#define CONGESTION_CONTROL_INTERVAL_MS 200
#define CONGESTION_SHIELD_SPIKE_MIN_LOSS 0.005

CHIAKI_EXPORT void chiaki_congestion_control_filter_window(uint64_t received, uint64_t lost,
		double packet_loss_max, uint32_t consecutive_loss_windows, double *packet_loss_ema,
		uint64_t *received_out, uint64_t *lost_out)
{
	uint64_t total = received + lost;
	double raw_loss = total > 0 ? (double)lost / (double)total : 0.0;

	*packet_loss_ema = *packet_loss_ema * 0.65 + raw_loss * 0.35;

	double reported_loss = raw_loss;
	if(consecutive_loss_windows <= 1 && raw_loss < 0.25)
	{
		// Single brief jitter window: report the smoothed EMA. The shield absorbs the jump
		// past the configured loss cap, but never below what was actually measured
		// (see the clamp below), so an extreme window is still reported as extreme.
		reported_loss = *packet_loss_ema;
	}
	if(reported_loss > packet_loss_max)
		reported_loss = packet_loss_max;

	if(total > 0)
	{
		int64_t reported_lost = (int64_t)((double)total * reported_loss + 0.5);
		if(reported_lost > (int64_t)total)
			reported_lost = (int64_t)total;
		// The shield may only ever smooth a spike upwards (towards more reported loss,
		// so the console eases off sooner). It must never make the loss look smaller
		// than it actually is, otherwise the console keeps the bitrate high and we
		// enter a loss/recovery sawtooth. Loss-free windows therefore always report
		// exactly the measured counters.
		if(raw_loss == 0.0)
			reported_lost = 0;
		else if(reported_lost < (int64_t)lost)
			reported_lost = (int64_t)lost;
		lost = (uint64_t)reported_lost;
		received = total - lost;
	}

	*received_out = received;
	*lost_out = lost;
}

static void *congestion_control_thread_func(void *user)
{
	ChiakiCongestionControl *control = user;
	chiaki_thread_set_affinity(CHIAKI_THREAD_NAME_CONGESTION);

	ChiakiErrorCode err = chiaki_bool_pred_cond_lock(&control->stop_cond);
	if(err != CHIAKI_ERR_SUCCESS)
		return NULL;

	while(true)
	{
		err = chiaki_bool_pred_cond_timedwait(&control->stop_cond, CONGESTION_CONTROL_INTERVAL_MS);
		if(err != CHIAKI_ERR_TIMEOUT)
			break;

		uint64_t received;
		uint64_t lost;
		chiaki_packet_stats_get(control->stats, true, &received, &lost);
		ChiakiTakionCongestionPacket packet = { 0 };
		uint64_t total = received + lost;
		double raw_loss = total > 0 ? (double)lost / (double)total : 0.0;
		control->packet_loss = raw_loss;

		// Congestion Shield (EMA + single-window spike filter):
		// Ignore isolated 200 ms Wi-Fi micro-jitter spikes so PS5 doesn't crush bitrate/resolution,
		// while still reporting sustained congestion honestly.
		if(raw_loss > CONGESTION_SHIELD_SPIKE_MIN_LOSS)
			control->consecutive_loss_windows++;
		else
			control->consecutive_loss_windows = 0;

		chiaki_congestion_control_filter_window(received, lost, control->packet_loss_max,
				control->consecutive_loss_windows, &control->packet_loss_ema,
				&received, &lost);

		if(received > UINT16_MAX || lost > UINT16_MAX)
		{
			CHIAKI_LOGW(control->takion->log, "Congestion counters overflow the packet fields (%llu received, %llu lost), clamping",
				(unsigned long long)received, (unsigned long long)lost);
			if(received > UINT16_MAX)
				received = UINT16_MAX;
			if(lost > UINT16_MAX)
				lost = UINT16_MAX;
		}

		packet.received = (uint16_t)received;
		packet.lost = (uint16_t)lost;
		CHIAKI_LOGV(control->takion->log, "Sending Congestion Control Packet, received: %u, lost: %u",
			(unsigned int)packet.received, (unsigned int)packet.lost);
		chiaki_takion_send_congestion(control->takion, &packet);
	}

	chiaki_bool_pred_cond_unlock(&control->stop_cond);
	return NULL;
}

CHIAKI_EXPORT ChiakiErrorCode chiaki_congestion_control_start(ChiakiCongestionControl *control, ChiakiTakion *takion, ChiakiPacketStats *stats, double packet_loss_max)
{
	control->takion = takion;
	control->stats = stats;
	control->packet_loss_max = packet_loss_max;
	control->packet_loss = 0;
	control->packet_loss_ema = 0;
	control->consecutive_loss_windows = 0;

	ChiakiErrorCode err = chiaki_bool_pred_cond_init(&control->stop_cond);
	if(err != CHIAKI_ERR_SUCCESS)
		return err;

	err = chiaki_thread_create(&control->thread, congestion_control_thread_func, control);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		chiaki_bool_pred_cond_fini(&control->stop_cond);
		return err;
	}

	chiaki_thread_set_name(&control->thread, "Chiaki Congestion Control");

	return CHIAKI_ERR_SUCCESS;
}

CHIAKI_EXPORT ChiakiErrorCode chiaki_congestion_control_stop(ChiakiCongestionControl *control)
{
	ChiakiErrorCode err = chiaki_bool_pred_cond_signal(&control->stop_cond);
	if(err != CHIAKI_ERR_SUCCESS)
		return err;

	err = chiaki_thread_join(&control->thread, NULL);
	if(err != CHIAKI_ERR_SUCCESS)
		return err;
	control->thread.thread = 0;

	return chiaki_bool_pred_cond_fini(&control->stop_cond);
}
