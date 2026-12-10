"""RETIRED. This was never authentication, and it is no longer reachable.

## WHAT THIS WAS

A development-only stub that read `X-Dev-Student-UID` from the request and
trusted it completely. Its own original docstring said so in as many words:

> THIS IS NOT AUTHENTICATION.
> It reads a request header and trusts it completely. That is the entire
> mechanism, and it is why the prototype must never be exposed to a network:
> anyone who can reach it can claim any student identity, and nothing here can
> tell.

## WHY IT IS GONE

Phase 2.5 proved, with a live probe rather than by reading, that the hole was
still open on the live routes. A device holding its own valid credential
submitted an attempt with a header naming a DIFFERENT student, and the server
answered 200 and persisted the header's value:

    student_uid = 'student-SPOOF-...'   <- the client's claim
    student_id  = 1                    <- the credential's real student

One official record, naming two different students.

The identity that matters had already been correct since migration 005 - it is
`student_id`, resolved server-side from the device credential. What was still
wrong is that the second, attacker-controlled column was persisted, read back,
and reported on alongside it.

The routes no longer read any identity from the request. `authorize`,
`attempts:submit` and `attempts:sync` all derive the student - and the pseudonym
that gets stored - from the credential alone. See `ClassroomSessions.bound_device`
and `classroom._assigned_student_uid`.

## WHY THE FUNCTION IS KEPT, RAISING

Deleting it outright would leave a clean-looking import that someone could add
back in a later change without noticing what it was. The stubs below raise a
loud, specific error instead, so the attempt to reintroduce client-supplied
identity fails immediately and says why, rather than silently restoring a
vulnerability that has already shipped once.

A caller that still sends the header is unaffected: the header is simply
ignored now. Clients may keep sending it for correlation; it decides nothing.
"""

from __future__ import annotations

from . import errors

_RETIRED = (
    "reading a student identity from the request is no longer supported; "
    "the identity comes from the device credential (see "
    "ClassroomSessions.bound_device)"
)


def identify(headers) -> str:
    """REFUSED. This used to trust `X-Dev-Student-UID` and must not again.

    Raises rather than returning anything. There is no call site left in the
    server: `authenticate` was removed from every live route in Phase 2.5.
    """
    raise errors.ApiError(errors.NOT_AUTHENTICATED, _RETIRED)