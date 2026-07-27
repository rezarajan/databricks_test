from __future__ import annotations

from edu_datagen.idalloc import IdAllocator


def test_ids_start_at_one_and_increment():
    ids = IdAllocator()
    assert ids.next("students") == 1
    assert ids.next("students") == 2
    assert ids.next("students") == 3


def test_ids_are_independent_per_table():
    ids = IdAllocator()
    assert ids.next("students") == 1
    assert ids.next("schools") == 1
    assert ids.next("students") == 2


def test_peek_does_not_consume():
    ids = IdAllocator()
    assert ids.peek("students") == 1
    assert ids.peek("students") == 1
    assert ids.next("students") == 1
    assert ids.peek("students") == 2


def test_fast_forward_only_moves_forward():
    ids = IdAllocator()
    ids.next("students")  # consumes 1
    ids.fast_forward("students", 100)
    assert ids.next("students") == 100
    ids.fast_forward("students", 50)  # should not move backwards
    assert ids.next("students") == 101
