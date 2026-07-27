from __future__ import annotations

import pytest

from edu_datagen.cli import build_parser


def test_help_exits_zero(capsys):
    parser = build_parser()
    with pytest.raises(SystemExit) as exc:
        parser.parse_args(["--help"])
    assert exc.value.code == 0
    out = capsys.readouterr().out
    assert "seed" in out
    assert "tick" in out
    assert "summary" in out


def test_seed_defaults():
    parser = build_parser()
    args = parser.parse_args(["seed"])
    assert args.seed == 42
    assert args.scale == 1.0
    assert args.start_year == 2025
    assert args.drop is False


def test_seed_overrides():
    parser = build_parser()
    args = parser.parse_args(
        ["seed", "--seed", "7", "--scale", "0.1", "--start-year", "2030", "--drop"]
    )
    assert args.seed == 7
    assert args.scale == 0.1
    assert args.start_year == 2030
    assert args.drop is True


def test_tick_defaults():
    parser = build_parser()
    args = parser.parse_args(["tick"])
    assert args.seed == 42
    assert args.days == 1


def test_summary_parses():
    parser = build_parser()
    args = parser.parse_args(["summary"])
    assert args.command == "summary"


def test_no_command_errors():
    parser = build_parser()
    with pytest.raises(SystemExit):
        parser.parse_args([])
