// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include <munit.h>

#include <chiaki/videoreceiver.h>

// The keyframe recovery logic must never stop asking for a keyframe, and it must keep the
// fast cadence at the start: a lost keyframe should be recovered within a few hundred ms,
// while a console that is slow to answer must not freeze the picture for good.

static MunitResult test_fast_backoff_first(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(0, 3), ==, 200);
	munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(1, 3), ==, 400);
	munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(2, 3), ==, 800);
	return MUNIT_OK;
}

static MunitResult test_settles_on_steady_cadence(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	for(uint32_t retries = 3; retries < 1000; retries += 37)
		munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(retries, 3), ==, CHIAKI_VIDEO_IDR_RETRY_STEADY_MS);
	// The counter keeps growing without giving up (no wrap-around into the fast path).
	munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(UINT32_MAX, 3), ==, CHIAKI_VIDEO_IDR_RETRY_STEADY_MS);
	return MUNIT_OK;
}

static MunitResult test_cadence_is_bounded(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	// However the backoff is configured, the wait between requests is never longer than the
	// steady cadence: an unanswered request is retried, not abandoned.
	for(uint32_t retries = 0; retries < 64; retries++)
	{
		for(uint32_t backoff_max = 1; backoff_max < 16; backoff_max++)
			munit_assert_uint64(chiaki_video_receiver_idr_retry_interval_ms(retries, backoff_max), <=, CHIAKI_VIDEO_IDR_RETRY_STEADY_MS);
	}
	return MUNIT_OK;
}

MunitTest tests_video_receiver[] = {
	{ "/idr_retry_fast_backoff", test_fast_backoff_first, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/idr_retry_steady", test_settles_on_steady_cadence, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/idr_retry_bounded", test_cadence_is_bounded, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ NULL, NULL, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL }
};
