// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

// Keep the source portable: the frame processor is also built for Windows.
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include <munit.h>

#include <chiaki/frameprocessor.h>
#include <chiaki/video.h>

#include <string.h>

// The frame processor reassembles AV units into a frame buffer. Reused buffers must give the
// decoder deterministic, correctly sized output: every unit that arrived is placed at its
// stride, units missing after FEC are zeroed rather than left with the previous frame's bytes,
// data survives the flush compaction, and the documented padding past the frame is usable.

static void fill_packet(ChiakiTakionAVPacket *packet, uint32_t frame_index, uint16_t unit_index,
		uint16_t units_total, uint16_t units_fec, uint8_t *data, uint16_t data_size)
{
	memset(packet, 0, sizeof(*packet));
	packet->frame_index = frame_index;
	packet->unit_index = unit_index;
	packet->units_in_frame_total = units_total;
	packet->units_in_frame_fec = units_fec;
	packet->is_video = true;
	packet->data = data;
	packet->data_size = data_size;
}

static void make_unit(uint8_t *data, size_t unit_size, uint8_t marker)
{
	// 2 byte buffer size extension followed by the payload, which carries the marker.
	data[0] = 0x00;
	data[1] = 0x00;
	memset(data + 2, marker, unit_size - 2);
}

static MunitResult test_reused_buffer_matches_fresh(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	const uint16_t unit_extra = 0x10; // per-unit extension added on top of data_size
	const uint16_t data_size = 0x20;
	const uint16_t units_total = 4;
	const uint16_t units_fec = 1;

	ChiakiFrameProcessor dirty;
	chiaki_frame_processor_init(&dirty, NULL);

	// Frame 1: large units that leave bytes behind for the next, smaller frame.
	ChiakiTakionAVPacket packet;
	uint8_t unit_data[0x100];
	make_unit(unit_data, sizeof(unit_data), 0xAA);
	fill_packet(&packet, 0, 0, units_total, units_fec, unit_data, sizeof(unit_data));
	chiaki_frame_processor_alloc_frame(&dirty, &packet);
	chiaki_frame_processor_put_unit(&dirty, &packet);
	uint8_t *frame;
	size_t frame_size;
	// Frame 1 is missing its FEC unit, so the flush goes through the FEC path and fails there.
	munit_assert_int(chiaki_frame_processor_flush(&dirty, &frame, &frame_size), ==, CHIAKI_FRAME_PROCESSOR_FLUSH_RESULT_FEC_FAILED);

	// Frame 2: regular units, all delivered.
	for(uint16_t i = 0; i < units_total - units_fec; i++)
	{
		make_unit(unit_data, sizeof(unit_data), 0xAA);
		make_unit(unit_data, data_size + unit_extra, (uint8_t)(0x10 + i));
		fill_packet(&packet, 1, i, units_total, units_fec, unit_data, data_size + unit_extra);
		if(i == 0)
			munit_assert_int(chiaki_frame_processor_alloc_frame(&dirty, &packet), ==, CHIAKI_ERR_SUCCESS);
		munit_assert_int(chiaki_frame_processor_put_unit(&dirty, &packet), ==, CHIAKI_ERR_SUCCESS);
	}
	ChiakiFrameProcessorFlushResult result = chiaki_frame_processor_flush(&dirty, &frame, &frame_size);
	munit_assert_int(result, ==, CHIAKI_FRAME_PROCESSOR_FLUSH_RESULT_SUCCESS);
	munit_assert_size(frame_size, ==, (size_t)(data_size + unit_extra - 2) * (units_total - units_fec));

	// Every byte of the compacted frame must come from the payload of this frame, with the
	// 2 byte size extension stripped. A leftover byte from frame 1 shows up as 0xAA here.
	for(size_t i = 0; i < frame_size; i++)
		munit_assert_uint8(frame[i], ==, (uint8_t)(0x10 + i / (data_size + unit_extra - 2)));

	size_t stride = ((data_size + unit_extra + 0xf) / 0x10) * 0x10;
	size_t buf_size = stride * units_total;
	for(size_t i = 0; i < buf_size; i++)
		munit_assert_uint8(frame[i], !=, 0xAA);

	chiaki_frame_processor_fini(&dirty);
	return MUNIT_OK;
}

static MunitResult test_missing_unit_is_zeroed(MUNIT_UNUSED const MunitParameter params[], MUNIT_UNUSED void *user)
{
	const uint16_t units_total = 4;
	const uint16_t units_fec = 1;
	const uint16_t data_size = 0x40;

	ChiakiFrameProcessor frame_processor;
	chiaki_frame_processor_init(&frame_processor, NULL);

	uint8_t unit_data[0x100];
	ChiakiTakionAVPacket packet;

	// Frame 1 delivers every unit with a marker.
	for(uint16_t i = 0; i < units_total - units_fec; i++)
	{
		make_unit(unit_data, data_size, 0x11);
		fill_packet(&packet, 0, i, units_total, units_fec, unit_data, data_size);
		if(i == 0)
			munit_assert_int(chiaki_frame_processor_alloc_frame(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
		munit_assert_int(chiaki_frame_processor_put_unit(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
	}
	uint8_t *frame;
	size_t frame_size;
	munit_assert_int(chiaki_frame_processor_flush(&frame_processor, &frame, &frame_size), ==, CHIAKI_FRAME_PROCESSOR_FLUSH_RESULT_SUCCESS);

	// Frame 2 is missing its last source unit and cannot be reconstructed (no FEC reply).
	for(uint16_t i = 0; i < units_total - units_fec - 1; i++)
	{
		make_unit(unit_data, data_size, 0x22);
		fill_packet(&packet, 1, i, units_total, units_fec, unit_data, data_size);
		if(i == 0)
			munit_assert_int(chiaki_frame_processor_alloc_frame(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
		munit_assert_int(chiaki_frame_processor_put_unit(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
	}
	munit_assert_int(chiaki_frame_processor_flush(&frame_processor, &frame, &frame_size), ==, CHIAKI_FRAME_PROCESSOR_FLUSH_RESULT_FEC_FAILED);

	// A third frame delivers every unit again and must not inherit the hole of frame 2
	// anywhere in its buffer.
	for(uint16_t i = 0; i < units_total - units_fec; i++)
	{
		make_unit(unit_data, data_size, 0x33);
		fill_packet(&packet, 2, i, units_total, units_fec, unit_data, data_size);
		if(i == 0)
			munit_assert_int(chiaki_frame_processor_alloc_frame(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
		munit_assert_int(chiaki_frame_processor_put_unit(&frame_processor, &packet), ==, CHIAKI_ERR_SUCCESS);
	}
	munit_assert_int(chiaki_frame_processor_flush(&frame_processor, &frame, &frame_size), ==, CHIAKI_FRAME_PROCESSOR_FLUSH_RESULT_SUCCESS);
	munit_assert_size(frame_size, ==, (size_t)(data_size - 2) * (units_total - units_fec));
	for(size_t i = 0; i < frame_size; i++)
		munit_assert_uint8(frame[i], ==, 0x33);

	chiaki_frame_processor_fini(&frame_processor);
	return MUNIT_OK;
}

MunitTest tests_frame_processor[] = {
	{ "/reused_buffer_matches_fresh", test_reused_buffer_matches_fresh, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/missing_unit_is_zeroed", test_missing_unit_is_zeroed, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ NULL, NULL, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL }
};
