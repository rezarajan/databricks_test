from __future__ import annotations

from pathlib import Path

from edu_quality.cli import DEFAULT_TARGET_DIR, _build_parser


class TestArgParsing:
    def test_load_command_defaults(self):
        parser = _build_parser()
        args = parser.parse_args(["load"])
        assert args.command == "load"
        assert args.target_dir == DEFAULT_TARGET_DIR

    def test_load_command_target_dir_override(self):
        parser = _build_parser()
        args = parser.parse_args(["load", "--target-dir", "/tmp/some-target"])
        assert args.target_dir == Path("/tmp/some-target")

    def test_verbose_flag(self):
        parser = _build_parser()
        args = parser.parse_args(["-v", "load"])
        assert args.verbose is True
