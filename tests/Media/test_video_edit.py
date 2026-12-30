"""Scripts/Media/Video/video_edit.py: the rules that decide what the video looks like, without ffmpeg,
whisper or Pillow (Pillow is replaced by a mock before the import, ffprobe/ffmpeg/curl calls are mocked).

Scenario map:
  time text      clock formats minutes:seconds; seconds accepts 75, 75.5 and 1:15; local_time of nothing
  parse_fast     CLIP:START-END[xF], default factor, clip out of range and bad text exit
  timeline       one clip at the speed; a fast stretch splits it into pieces and shortens the output;
                 overlapping or out-of-range stretches are clamped; output start times accumulate
  to_output      a source second maps to output time, or None inside a fast-forward
  atempo/audio   factors above 2 are chained; fast stretches are silenced; pieces are concatenated
  loudness       the last integrated value of the report; the target when there is none
  blocks         break at long pauses, at sentence ends after 5 words, and keep to two lines
  split_points   cuts in silences between caption blocks, none over the limit, similar-length parts
  inputs         a folder's videos only, sorted by recording time then name; words file location
  is_video       needs a video stream and a duration
  main           no inputs and no earlier run exits; --list prints clips and renders nothing
"""
import contextlib
import importlib.util
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[2] / "Scripts" / "Media" / "Video" / "video_edit.py"


def load_module():
    with mock.patch.dict(sys.modules, {"PIL": mock.MagicMock()}):
        spec = importlib.util.spec_from_file_location("kings_video_edit", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    return module


class FakeDraw:
    """Every character is 10 px wide, so a line holds MAX_W / 10 characters."""

    def textlength(self, text, font=None):
        return 10 * len(text)


def word(start, end, text):
    return {"start": start, "end": end, "text": text}


class VideoCase(unittest.TestCase):
    def setUp(self):
        self.module = load_module()
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(self.tmp, ignore_errors=True))

    def lengths(self, *values):
        """duration() answers these lengths, one per clip, in order."""
        patcher = mock.patch.object(self.module, "duration", side_effect=list(values))
        patcher.start()
        self.addCleanup(patcher.stop)


class TestTimeText(VideoCase):
    def test_clock_formats_minutes_and_tenths(self):
        # Given / When / Then
        self.assertEqual(self.module.clock(0), "0:00.0")
        self.assertEqual(self.module.clock(75.5), "1:15.5")
        self.assertEqual(self.module.clock(605), "10:05.0")

    def test_seconds_accepts_plain_decimal_and_minute_forms(self):
        # Given / When / Then
        self.assertEqual(self.module.seconds("75"), 75)
        self.assertEqual(self.module.seconds("75.5"), 75.5)
        self.assertEqual(self.module.seconds("1:15"), 75)

    def test_local_time_without_a_stamp_is_unknown(self):
        # Given / When / Then
        self.assertEqual(self.module.local_time(""), "unknown date")
        self.assertRegex(self.module.local_time("2026-03-04T10:20:30Z"), r"^2026-03-0[34] \d\d:\d\d$")


class TestParseFast(VideoCase):
    def test_parse_fast_reads_clip_range_and_factor(self):
        # Given / When
        fast = self.module.parse_fast(["2:1:10-1:40x6", "1:5-10"], 2)
        # Then
        self.assertEqual(fast, {0: [(5.0, 10.0, 4.0)], 1: [(70.0, 100.0, 6.0)]})

    def test_parse_fast_rejects_bad_text_and_clips_out_of_range(self):
        # Given / When / Then
        for spec in ("nope", "3:1-2", "0:1-2", "1:5"):
            with self.assertRaises(SystemExit) as raised:
                self.module.parse_fast([spec], 2)
            self.assertIn(f"Bad --fast {spec!r}", str(raised.exception))


class TestTimeline(VideoCase):
    def test_timeline_of_a_plain_clip_is_one_piece_at_the_speed(self):
        # Given a 10 s clip at 1.25x
        self.lengths(10)
        # When
        pieces, total = self.module.timeline(["c1"], 1.25, {0: []})
        # Then
        self.assertEqual(pieces, [[(0.0, 10, 1.25, True, 0.0)]])
        self.assertAlmostEqual(total, 8.0)

    def test_timeline_splits_a_clip_around_a_fast_forward(self):
        # Given 60 s with 10-40 s at 6x
        self.lengths(60)
        # When
        pieces, total = self.module.timeline(["c1"], 1.0, {0: [(10, 40, 6.0)]})
        # Then audible, silent fast stretch, audible; output times accumulate
        self.assertEqual(pieces[0], [(0.0, 10, 1.0, True, 0.0), (10, 40, 6.0, False, 10.0), (40, 60, 1.0, True, 15.0)])
        self.assertAlmostEqual(total, 35.0)

    def test_timeline_clamps_overlapping_and_out_of_range_stretches(self):
        # Given a stretch past the end, and two that overlap
        self.lengths(30)
        # When
        pieces, total = self.module.timeline(["c1"], 1.0, {0: [(20, 50, 2.0), (5, 25, 2.0)]})
        # Then 5-25 first, then 25-30 (the overlap is cut), nothing left after
        self.assertEqual([(a, b, audible) for a, b, _, audible, _ in pieces[0]], [(0.0, 5, True), (5, 25, False), (25, 30, False)])

    def test_timeline_output_start_continues_across_clips(self):
        # Given two clips
        self.lengths(10, 20)
        # When
        pieces, total = self.module.timeline(["c1", "c2"], 2.0, {0: [], 1: []})
        # Then
        self.assertEqual(pieces[1][0][4], 5.0)
        self.assertAlmostEqual(total, 15.0)

    def test_to_output_maps_audible_seconds_and_hides_fast_forwards(self):
        # Given
        clip_pieces = [(0.0, 10, 1.0, True, 0.0), (10, 40, 6.0, False, 10.0), (40, 60, 1.0, True, 15.0)]
        # When / Then
        self.assertEqual(self.module.to_output(clip_pieces, 4), 4)
        self.assertIsNone(self.module.to_output(clip_pieces, 20))
        self.assertEqual(self.module.to_output(clip_pieces, 50), 25.0)
        self.assertIsNone(self.module.to_output(clip_pieces, 99))


class TestAudio(VideoCase):
    def test_atempo_chains_factors_above_two(self):
        # Given / When / Then
        self.assertEqual(self.module.atempo(1.25), "atempo=1.2500")
        self.assertEqual(self.module.atempo(2), "atempo=2.0000")
        self.assertEqual(self.module.atempo(6), "atempo=2,atempo=2,atempo=1.5000")

    def test_audio_graph_silences_fast_forwards_and_concats_every_piece(self):
        # Given one clip with an audible and a fast piece
        pieces = [[(0.0, 10, 1.0, True, 0.0), (10, 40, 4.0, False, 10.0)]]
        # When
        graph = self.module.audio_graph(pieces)
        # Then
        self.assertEqual(graph[0], "[0:a]asplit=2[as0_0][as0_1]")
        self.assertNotIn("volume=0", graph[1])
        self.assertIn("atrim=start=10.000:end=40.000", graph[2])
        self.assertIn("atempo=2,atempo=2.0000,volume=0,aresample=48000[a0_1]", graph[2])
        self.assertEqual(graph[-1], "[a0_0][a0_1]concat=n=2:v=0:a=1[ac]")

    def test_loudness_reads_the_last_integrated_value(self):
        # Given an ebur128 report with a running value and a final summary
        report = "  I:         -20.5 LUFS\nnoise\n  I:         -18.3 LUFS\n"
        completed = SimpleNamespace(stderr=report)
        # When
        with mock.patch.object(self.module.subprocess, "run", return_value=completed):
            value = self.module.loudness(["-i", "a.mov"], [[(0.0, 1, 1.0, True, 0.0)]])
        # Then
        self.assertEqual(value, -18.3)

    def test_loudness_without_a_measurement_falls_back_to_the_target(self):
        # Given
        completed = SimpleNamespace(stderr="nothing useful")
        # When
        with mock.patch.object(self.module.subprocess, "run", return_value=completed):
            value = self.module.loudness([], [[(0.0, 1, 1.0, True, 0.0)]])
        # Then
        self.assertEqual(value, self.module.TARGET_LUFS)


class TestBlocks(VideoCase):
    def blocks(self, words):
        return [[w["text"] for w in b] for b in self.module.blocks(words, FakeDraw(), None)]

    def test_blocks_start_a_new_block_after_a_long_pause(self):
        # Given a pause of 1 s between the second and third word
        words = [word(0, 0.4, "one"), word(0.5, 0.9, "two"), word(2.0, 2.4, "three")]
        # When / Then
        self.assertEqual(self.blocks(words), [["one", "two"], ["three"]])

    def test_blocks_end_at_a_sentence_end_once_there_are_five_words(self):
        # Given
        words = [word(i * 0.3, i * 0.3 + 0.2, t) for i, t in enumerate(["a", "b", "c", "d", "e.", "f"])]
        # When / Then
        self.assertEqual(self.blocks(words), [["a", "b", "c", "d", "e."], ["f"]])

    def test_blocks_do_not_end_a_short_sentence_early(self):
        # Given
        words = [word(0, 0.2, "Hi."), word(0.3, 0.5, "there")]
        # When / Then
        self.assertEqual(self.blocks(words), [["Hi.", "there"]])

    def test_blocks_stay_within_two_lines_and_cut_at_punctuation(self):
        # Given 30-character words: a line holds 92 characters, so three words fill a line
        long = "x" * 29
        texts = [long] * 5 + [long + ",", long, long, long, long, long, long, long]
        words = [word(i * 0.2, i * 0.2 + 0.1, t) for i, t in enumerate(texts)]
        # When
        result = self.blocks(words)
        # Then no block needs more than two lines (6 words), and no word is lost
        self.assertTrue(all(len(block) <= 6 for block in result))
        self.assertEqual(sum(len(b) for b in result), len(texts))


class TestSplitPoints(VideoCase):
    def test_split_points_without_the_need_to_split_is_empty(self):
        # Given
        # When / Then
        self.assertEqual(self.module.split_points(50, 60, []), [])

    def test_split_points_cut_in_a_silence_before_a_caption_block(self):
        # Given 100 s, parts of at most 60 s, a caption gap at 49.95 s
        events = [[0, 20, ["a"]], [20.5, 49, ["b"]], [50, 99, ["c"]]]
        # When
        points = self.module.split_points(100, 60, events)
        # Then the cut is the silence closest to half the length
        self.assertEqual(points, [49.95])

    def test_split_points_never_exceed_the_limit(self):
        # Given captions every 7 s with 1 s gaps over 200 s
        events = [[i * 7.0, i * 7.0 + 6.0, ["w"]] for i in range(28)]
        # When
        points = self.module.split_points(200, 60, events)
        # Then
        edges = [0.0] + points + [200]
        self.assertTrue(all(b - a <= 60 for a, b in zip(edges, edges[1:])))
        self.assertEqual(len(points), 3)

    def test_split_points_without_captions_cut_evenly(self):
        # Given
        # When
        points = self.module.split_points(120, 60, [])
        # Then
        self.assertEqual(points, [60.0])


class TestInputs(VideoCase):
    def test_collect_inputs_lists_a_folders_videos_sorted_by_recording_time_then_name(self):
        # Given a folder with videos and a text file
        folder = self.tmp / "clips"
        folder.mkdir()
        for name in ("b.MOV", "a.mp4", "c.mp4", "notes.txt"):
            (folder / name).write_text("x")
        stamps = {"a.mp4": "2026-01-02", "b.MOV": "2026-01-01", "c.mp4": "2026-01-02"}
        # When
        with mock.patch.object(self.module, "recorded_at", side_effect=lambda p: stamps[p.name]):
            files = self.module.collect_inputs([str(folder)], self.tmp / "raw", [])
        # Then
        self.assertEqual([f.name for f in files], ["b.MOV", "a.mp4", "c.mp4"])

    def test_collect_inputs_routes_links_to_their_downloader(self):
        # Given
        with mock.patch.object(self.module, "download_onedrive", return_value=[self.tmp / "o.mp4"]) as onedrive, \
                mock.patch.object(self.module, "download_quickshare", return_value=[self.tmp / "q.mp4"]) as quick, \
                mock.patch.object(self.module, "recorded_at", return_value=""):
            # When
            files = self.module.collect_inputs(["https://1drv.ms/f/x", "https://quick.test/s"], self.tmp / "raw", ["*.mp4"])
        # Then
        onedrive.assert_called_once_with("https://1drv.ms/f/x", self.tmp / "raw", ["*.mp4"])
        quick.assert_called_once_with("https://quick.test/s", self.tmp / "raw")
        self.assertEqual(sorted(f.name for f in files), ["o.mp4", "q.mp4"])

    def test_words_path_keeps_the_transcript_of_a_downloaded_clip_in_its_project(self):
        # Given a clip downloaded into another project's .work/raw
        clip = Path("/p/other/.work/raw/abc.mp4")
        # When / Then
        self.assertEqual(self.module.words_path(clip, Path("/p/mine/.work")), Path("/p/other/.work/abc.words.json"))
        self.assertEqual(self.module.words_path(Path("/v/clip.mov"), Path("/p/mine/.work")), Path("/p/mine/.work/clip.words.json"))

    def test_transcribe_keeps_an_existing_words_file(self):
        # Given a words file already edited by hand
        words = self.tmp / "clip.words.json"
        words.write_text("[]")
        # When
        result = self.module.transcribe(Path("/v/clip.mov"), self.tmp, "pt")
        # Then it is returned untouched, without loading the model
        self.assertEqual(result, words)
        self.assertEqual(words.read_text(), "[]")

    def test_is_video_needs_a_video_stream_and_a_duration(self):
        # Given
        cases = [
            ({"streams": [{"codec_type": "video"}], "format": {"duration": "3.5"}}, True),
            ({"streams": [{"codec_type": "audio"}], "format": {"duration": "3.5"}}, False),
            ({"streams": [{"codec_type": "video"}], "format": {"duration": "0"}}, False),
            ({}, False),
        ]
        for info, expected in cases:
            # When / Then
            with mock.patch.object(self.module, "probe", return_value=info):
                self.assertEqual(self.module.is_video("x"), expected, info)


class TestMain(VideoCase):
    def run_main(self, *argv):
        err = io.StringIO()
        with mock.patch("sys.argv", ["video-edit", "--out", str(self.tmp), *argv]), contextlib.redirect_stderr(err):
            self.module.main()
        return err.getvalue()

    def test_main_without_inputs_or_an_earlier_run_exits(self):
        # Given a new project
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.run_main("--name", "demo")
        self.assertEqual(str(raised.exception), "No inputs, and no earlier run of this project to reuse")

    def test_main_list_prints_the_clips_and_renders_nothing(self):
        # Given a clip
        clip = self.tmp / "a.mov"
        clip.write_text("x")
        # When
        with mock.patch.object(self.module, "recorded_at", return_value=""), \
                mock.patch.object(self.module, "duration", return_value=75.5), \
                mock.patch.object(self.module, "render") as render:
            error = self.run_main("--name", "demo", "--list", str(clip))
        # Then
        self.assertIn(f"1. a.mov  unknown date  1:15.5", error)
        render.assert_not_called()
        self.assertEqual(json.loads((self.tmp / "demo" / ".work" / "clips.json").read_text()), [str(clip.resolve())])

    def test_main_reuses_the_previous_clip_list_without_inputs(self):
        # Given a project that was listed before
        work = self.tmp / "demo" / ".work"
        work.mkdir(parents=True)
        (work / "clips.json").write_text(json.dumps(["/v/a.mov"]))
        # When
        with mock.patch.object(self.module, "recorded_at", return_value=""), \
                mock.patch.object(self.module, "duration", return_value=5):
            error = self.run_main("--name", "demo", "--list")
        # Then
        self.assertIn("1. a.mov", error)


if __name__ == "__main__":
    unittest.main()
