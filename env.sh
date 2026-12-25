# Shared by the build scripts. The build itself stays on this Mac (SwiftPM's database dislikes network shares).
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
unset SDKROOT
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
BUILD="${ENGINE_ROOM_BUILD:-$HOME/Library/Caches/EngineRoomBuild}"
JOBS="${ENGINE_ROOM_JOBS:-6}"
