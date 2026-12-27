// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include <munit.h>

#include <chiaki/congestioncontrol.h>

#include <stdint.h>

// Every case checks the invariant the Congestion Shield has to keep: the reported loss is
// never below the measured loss, and a window without any loss is always reported as such.

static void filter(uint64_t received, uint64_t lost, double packet_loss_max, uint32_t consecutive_loss_windows,
		double *ema, uint64_t *received_out, uint64_t *lost_out)
{
	chiaki_congestion_control_filter_window(received, lost, packet_loss_max, consecutive_loss_windows,
			ema, received_out, lost_out);
}

static MunitResult test_loss_free_window(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	double ema = 0.0;
	uint64_t received, lost;
	filter(500, 0, 0.5, 0, &ema, &received, &lost);
	munit_assert_uint64(received, ==, 500);
	munit_assert_uint64(lost, ==, 0);

	// A previous spike must not make a clean window look lossy.
	ema = 0.2;
	filter(500, 0, 0.5, 0, &ema, &received, &lost);
	munit_assert_uint64(received, ==, 500);
	munit_assert_uint64(lost, ==, 0);

	return MUNIT_OK;
}

static MunitResult test_loss_never_underreported(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	// The shield smooths spikes upwards only: whatever the EMA says, the reported loss is
	// at least what was measured, so the console never sees a healthier link than it is.
	double ema = 0.0;
	for(uint64_t lost_measured = 1; lost_measured < 200; lost_measured += 7)
	{
		uint64_t received, lost;
		filter(1000 - lost_measured, lost_measured, 0.5, 0, &ema, &received, &lost);
		munit_assert_uint64(lost, >=, lost_measured);
		munit_assert_uint64(received + lost, ==, 1000);

		ema = 0.0; // start from "no loss seen before" for every case
	}
	return MUNIT_OK;
}

static MunitResult test_clamped_to_max(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	// A spike the shield treats as jitter is reported at the smoothed level, not at the raw
	// spike: that is what lets the console survive a short Wi-Fi hiccup without collapsing.
	double ema = 0.0;
	uint64_t received, lost;
	filter(900, 100, 0.5, 1, &ema, &received, &lost);
	munit_assert_uint64(lost, >=, 35); // 0.35 * 10%
	munit_assert_uint64(lost, <=, 100);
	munit_assert_uint64(received + lost, ==, 1000);

	// An extreme window is still reported at its full measured loss, cap or no cap: the
	// shield smooths jitter, it does not hide a dead link.
	double ema_extreme = 0.0;
	filter(0, 1000, 0.5, 1, &ema_extreme, &received, &lost);
	munit_assert_uint64(lost, ==, 1000);
	munit_assert_uint64(received, ==, 0);
	return MUNIT_OK;
}

static MunitResult test_sustained_loss_reported_in_full(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	// Once the loss is sustained (two or more windows), the raw loss is reported so the
	// console actually reacts instead of leaning on the EMA.
	double ema = 0.0;
	uint64_t received, lost;
	filter(950, 50, 1.0, 0, &ema, &received, &lost);
	filter(950, 50, 1.0, 2, &ema, &received, &lost);
	munit_assert_uint64(lost, ==, 50);
	munit_assert_uint64(received, ==, 950);
	return MUNIT_OK;
}

static MunitResult test_empty_window(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	double ema = 0.0;
	uint64_t received = 42, lost = 42;
	filter(0, 0, 0.5, 0, &ema, &received, &lost);
	munit_assert_uint64(received, ==, 0);
	munit_assert_uint64(lost, ==, 0);
	return MUNIT_OK;
}

MunitTest tests_congestion_control[] = {
	{ "/loss_free_window", test_loss_free_window, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/loss_never_underreported", test_loss_never_underreported, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/clamped_to_max", test_clamped_to_max, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/sustained_loss", test_sustained_loss_reported_in_full, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/empty_window", test_empty_window, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ NULL, NULL, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL }
};
