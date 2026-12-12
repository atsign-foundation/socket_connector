## 2.8.1

- fix: keep-alive is no longer applied to a unix-domain socket, which has
  no TCP keep-alive, so a connector with a unix-socket side stops logging
  "SocketKeepAlive: failed to set" for it

## 2.8.0

- feat: `halfCloseTimeout`, on `SocketConnector` and every factory. With it
  set, a side that ends what it sends (a half-close) still receives what the
  far side sends afterwards: the far side is written everything, has the
  write half of its socket shut down, and is relayed from until it ends too.
  The connection closes regardless once nothing has been relayed for
  `halfCloseTimeout`. The default, zero, closes a connection as soon as
  either side ends, as before. It is at most
  `SocketConnector.maxHalfCloseTimeout`, two minutes: the constructor
  refuses a longer one.
- feat: `Side.readEnded` and `Side.writeEnded` say which half of a
  half-closed side's socket has ended.

## 2.7.0

- feat: `connectionClosedStream` emits each `Connection` once both of its
  sides have been destroyed; `Side.closedAt` records when each side was.
- feat: `connectionClosedStream` closes once every socket the connector
  handled has been destroyed, up to `closeFlushTimeout` after `done`
  completes.
- feat: a connection whose peer stops reading starts closing no later than
  one second plus `stalledFlushTimeout` (default 2 minutes) after data first
  waits for that peer, however little is queued.
- fix: a closing side is destroyed within `closeFlushTimeout` (default 30
  seconds), even when its peer stops reading or resets, including every side
  that `close()` closes.
- fix: `close()` also destroys a side that is still authenticating, and a side
  B that `serverToSocket` connects while `close()` runs.
- fix: `handleSingleConnection()` on a closed connector destroys the side's
  socket before it throws `StateError`.

## 2.6.1

- fix: `close()` now closes established connections too, as documented;
  they used to stay open.

## 2.6.0

- feat: `ChunkTransformer`, a synchronous per-chunk alternative to
  `DataTransformer` for transforms that need no buffering.
- fix: a failed side-B connect, or a throwing `beforeJoining`/`onConnect`, no
  longer leaks the connected socket.
- fix: the 2.5.0 backpressure flush could race a write and close a relay side
  mid-stream, or stall one direction for good.

## 2.5.0

- feat: bound in-process buffering with flush-gated backpressure. `Socket.add`
  never blocks, so a writer that outran the far side used to inflate the
  relaying process's memory without limit (gigabytes observed under iperf3).
  Once more than `SocketConnector.bufferHighWaterMark` bytes (default 4 MiB,
  per relay direction) have been added to the far socket, the connector
  pauses reading until `Socket.flush()` confirms the OS accepted them, so
  TCP throttles the sender to the speed of the slowest link. On the
  transformer path, pauses now propagate through the intermediate
  `StreamController` to the source socket (provided the transformer forwards
  pauses, as `stream.map` and friends do)
- feat: set TCP keep-alive options on every socket accepted or created. Enabled
  by default (idle 60s, interval 10s, count 5); override via the new
  `SocketKeepAlive` parameter on all `SocketConnector` factory methods
- fix: `SocketConnector.gracePeriodPassed` is now a read-only getter (it used
  to be a mutable field, so this is technically a breaking change, but mutable
  never made any sense and nobody uses it that way)

## 2.4.1

- feat: add `stats` method to SocketConnector; returns stats like number of
  sockets created in a session, bytes transferred in both directions, ip 
  addresses used, etc

## 2.3.3

- fix: ensure serverToSocket handles sockets in strict sequence as they are
  accepted
- fix: ensure that, when one side is closed, all data received from that side 
  has been delivered to the other side before closing the other side

## 2.3.2

- fix: stability under load
  - ensure that socket.done is handled in all cases
  - check a side's state before attempting to write to that side's socket

## 2.3.1

- fix: correctly handle situation where a socket has been closed but the other
  side is still writing to it

## 2.3.0

- feat: Add `authTimeout` property to SocketConnector. Previously this was
  hard-coded to 5 seconds which is a bit restrictive for slow network
  connections. It now defaults to 30 seconds but may be set at time of
  construction
- feat: added `authTimeout` parameter to `serverToServer`; this is provided
  to the SocketConnector constructor
- feat: added `backlog` parameter to `serverToServer`; this is provided to
  the ServerSocket.bind call
- feat: added `backlog` parameter to `serverToSocket`; this is provided to
  the ServerSocket.bind call
- fix: reordered some code in `_destroySide` so it handles internal state
  before trying to destroy sockets
- fix: added `catchError` blocks for everywhere we're calling 
  `handleSingleConnection` when wrapped in `unawaited`
- More logging (when in verbose mode)

## 2.2.0

- feat: Enhance serverToSocket adding optional parameter `beforeJoining` which
  will be called before a socket pair is actually joined together. Thus,
  different transformers can be used for each socket pair.

## 2.1.0

- Added `multi` parameter to `SocketConnector.serverToSocket` - whether to
  create new connections on the "B" side every time there is a new "A" side
  connection to the bound server port. Also added `onConnect` parameter,
  so that callers can be informed when every new connection is made, and
  can thus take whatever action they require.
- feat: Added grace period so that SocketConnector doesn't close until both
  (a) initial timeout has expired and (b) number of established connections
  is zero or has dropped to zero

## 2.0.1

- Removed an unnecessary dependency

## 2.0.0

- Added support for requiring client sockets to be authenticated in some
  app-defined way before they will be connected to the other side
- Added support for app-defined data transformers which can be used to
  transform the data while sending from A to B, and vice versa. Useful for
  adding traffic encryption, for example.
- Refactored for readability
- Multiple breaking changes to improve API readability
- More documentation
- More tests

## 1.0.11

- Added close function to SocketConnector

## 1.0.10

- Small format error to get to 140/140 on pub.dev

## 1.0.9

- Improved network throughput of socket_connector

## 1.0.8

- Added connection timeout if only one side connects

## 1.0.7

- fix change log

## 1.0.6

- Bug fix with closing sockets.

## 1.0.5

- Ready for isolates

## 1.0.4

- Formatted with dart format 140/140 (I hope)

## 1.0.3

- Included dart docs and formatted with dart format

## 1.0.2

- Updated library name to match src

## 1.0.1

- Improved RegEx to show as much ascii as possible when using verbose option

## 1.0.0

- Initial version.
