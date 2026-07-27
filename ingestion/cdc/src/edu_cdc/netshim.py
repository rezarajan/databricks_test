"""Local-dev DNS alias shim.

The Iceberg REST catalog (Lakekeeper) advertises in-cluster endpoints
(``http://lakekeeper:8181``, ``s3.endpoint http://minio:9000``) in its
``/v1/config`` and table-load responses, and the REST spec makes those
server-side values override the client-configured URI. When `edu-cdc` runs on
the host (outside the kind cluster), those service names don't resolve — but
the kind NodePort mapping exposes the same ports on 127.0.0.1.

``EDU_CDC_HOST_ALIASES`` (comma-separated ``name=ip`` pairs) installs a
process-local ``socket.getaddrinfo`` alias table covering every HTTP client in
this process (requests, s3fs/aiohttp). Default is the local-dev mapping; set it
to an empty string to disable (e.g. when running inside the cluster, where
service DNS resolves natively). This shim exists only because /etc/hosts needs
root; it never leaves this process.
"""

from __future__ import annotations

import os
import socket

DEFAULT_ALIASES = "lakekeeper=127.0.0.1,minio=127.0.0.1"

_installed = False


def parse_aliases(raw: str) -> dict[str, str]:
    aliases: dict[str, str] = {}
    for pair in raw.split(","):
        pair = pair.strip()
        if not pair:
            continue
        name, _, ip = pair.partition("=")
        if name.strip() and ip.strip():
            aliases[name.strip()] = ip.strip()
    return aliases


def install() -> dict[str, str]:
    """Install the alias table once; returns the active aliases."""
    global _installed
    aliases = parse_aliases(os.environ.get("EDU_CDC_HOST_ALIASES", DEFAULT_ALIASES))
    if _installed or not aliases:
        return aliases

    real_getaddrinfo = socket.getaddrinfo

    def aliased_getaddrinfo(host, *args, **kwargs):  # type: ignore[no-untyped-def]
        return real_getaddrinfo(aliases.get(host, host), *args, **kwargs)

    socket.getaddrinfo = aliased_getaddrinfo  # type: ignore[assignment]
    _installed = True
    return aliases
