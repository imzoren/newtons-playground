"""Entry point: `python -m app` starts the local prototype.

Deliberately thin. The real work is in the modules it imports, so the server can
be replaced - by a WSGI app, by Edge Functions, by anything - without touching
the verification, the store or the schema.
"""

from __future__ import annotations

from . import server


def main() -> None:
    server.serve()


if __name__ == "__main__":
    main()
