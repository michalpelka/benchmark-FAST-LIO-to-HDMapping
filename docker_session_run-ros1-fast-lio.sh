#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_NAME='fast-lio_noetic'
TMUX_SESSION='ros1_session'

DATASET_CONTAINER_DIR='/ros_ws/dataset'
BAG_OUTPUT_CONTAINER='/ros_ws/recordings'

RECORDED_BAG_NAME="recorded-fast-lio.bag"
HDMAPPING_OUT_NAME="output_hdmapping"

# Which FAST_LIO launch file to run, overridable per dataset, e.g. for reg-1.bag (mid360):
#   LAUNCH_PKG=fast_lio LAUNCH_FILE=mapping_mid360.launch ./docker_session_run-ros1-fast-lio.sh reg-1.bag .
LAUNCH_PKG="${LAUNCH_PKG:-fast-lio-to-hdmapping}"
LAUNCH_FILE="${LAUNCH_FILE:-mapping_pandarqt64.launch}"

usage() {
  echo "Usage:"
  echo "  $0 [--build] <input.bag> [<input2.bag> ...] <output_dir>"
  echo "  $0 [--build] <dir_of_bags> <output_dir>"
  echo
  echo "Pass several bag files (e.g. the parts from 'rosbag record --split', or a split"
  echo "sequence like part_0.bag/part_1.bag) to play them back merged in timestamp order,"
  echo "or pass a single directory containing *.bag files to merge everything found in it."
  echo
  echo "If no bag/output args are provided (and --build isn't given either), a GUI file"
  echo "selector will be used (single file only)."
  echo
  echo "The docker image '$IMAGE_NAME' is built automatically if it doesn't exist yet."
  echo "  --build     only (re)build the image, then exit - no bag is processed"
  echo "  REBUILD=1   force a rebuild even if the image already exists"
  exit 1
}

echo "=== FAST-LIO rosbag pipeline ==="

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
fi

BUILD_ONLY=0
if [[ "$1" == "--build" ]]; then
  BUILD_ONLY=1
  shift
fi

if [[ "$REBUILD" == "1" ]] || ! docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
  echo "=== Building image '$IMAGE_NAME' from $SCRIPT_DIR ==="
  docker build -t "$IMAGE_NAME" "$SCRIPT_DIR"
else
  echo "=== Image '$IMAGE_NAME' already present, skipping build (set REBUILD=1 to force) ==="
fi

if [[ $BUILD_ONLY -eq 1 ]]; then
  echo "=== --build requested, exiting ==="
  exit 0
fi

DATASET_INPUT_ARGS=()
if [[ $# -ge 2 ]]; then
  BAG_OUTPUT_HOST="${@: -1}"
  DATASET_INPUT_ARGS=("${@:1:$#-1}")
elif [[ $# -eq 0 ]]; then
  command -v zenity >/dev/null || {
    echo "Error: zenity is not available"
    exit 1
  }
  DATASET_INPUT_ARGS=("$(zenity --file-selection --title="Select BAG file")")
  BAG_OUTPUT_HOST=$(zenity --file-selection --directory --title="Select output directory")
else
  usage
fi

if [[ ${#DATASET_INPUT_ARGS[@]} -eq 0 || -z "${DATASET_INPUT_ARGS[0]}" || -z "$BAG_OUTPUT_HOST" ]]; then
  echo "Error: no file or directory selected"
  exit 1
fi

# resolve DATASET_INPUT_ARGS (bag files, or one directory of bag files) into a sorted
# list of host bag paths, mirroring the multi-bag support in the 'listener' converter
DATASET_HOST_PATHS=()
if [[ ${#DATASET_INPUT_ARGS[@]} -eq 1 && -d "${DATASET_INPUT_ARGS[0]}" ]]; then
  while IFS= read -r -d '' f; do
    DATASET_HOST_PATHS+=("$f")
  done < <(find "${DATASET_INPUT_ARGS[0]}" -maxdepth 1 -type f -name '*.bag' -print0 | sort -z)
else
  DATASET_HOST_PATHS=("${DATASET_INPUT_ARGS[@]}")
fi

if [[ ${#DATASET_HOST_PATHS[@]} -eq 0 ]]; then
  echo "Error: no .bag files found"
  exit 1
fi

for p in "${DATASET_HOST_PATHS[@]}"; do
  if [[ ! -f "$p" ]]; then
    echo "Error: BAG file does not exist: $p"
    exit 1
  fi
done

mkdir -p "$BAG_OUTPUT_HOST"
BAG_OUTPUT_HOST=$(realpath "$BAG_OUTPUT_HOST")

# mount each host bag under its own basename inside the container, and build the
# space-joined container-side path list 'rosbag play' will receive
DATASET_VOLUME_ARGS=()
DATASET_CONTAINER_PATHS=()
for i in "${!DATASET_HOST_PATHS[@]}"; do
  DATASET_HOST_PATHS[$i]=$(realpath "${DATASET_HOST_PATHS[$i]}")
  base="$(basename "${DATASET_HOST_PATHS[$i]}")"
  container_path="$DATASET_CONTAINER_DIR/$base"
  DATASET_VOLUME_ARGS+=(-v "${DATASET_HOST_PATHS[$i]}:$container_path:ro")
  DATASET_CONTAINER_PATHS+=("$container_path")
done
DATASET_CONTAINER_PATHS_STR="${DATASET_CONTAINER_PATHS[*]}"

echo "Input bags (${#DATASET_HOST_PATHS[@]}):"
printf '  %s\n' "${DATASET_HOST_PATHS[@]}"
echo "Output dir: $BAG_OUTPUT_HOST"
echo "Launch    : $LAUNCH_PKG $LAUNCH_FILE"

xhost +local:docker >/dev/null

docker run -it --rm \
  --network host \
  -e DISPLAY=$DISPLAY \
  -e ROS_HOME=/tmp/.ros \
  -e LAUNCH_PKG="$LAUNCH_PKG" \
  -e LAUNCH_FILE="$LAUNCH_FILE" \
  -u 1000:1000 \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  "${DATASET_VOLUME_ARGS[@]}" \
  -v "$BAG_OUTPUT_HOST":"$BAG_OUTPUT_CONTAINER" \
  "$IMAGE_NAME" \
  /bin/bash -c '

    tmux new-session -d -s '"$TMUX_SESSION"'

    # ---------- PANEL 1: ROS launch ----------
    tmux send-keys -t '"$TMUX_SESSION"' '\''sleep 5
source /opt/ros/noetic/setup.bash
source /ros_ws/devel/setup.bash
roslaunch $LAUNCH_PKG $LAUNCH_FILE use_sim_time:=true
'\'' C-m

    # ---------- PANEL 2: rosbag record ----------
    tmux split-window -v -t '"$TMUX_SESSION"'
    tmux send-keys -t '"$TMUX_SESSION"' '\''sleep 2
source /opt/ros/noetic/setup.bash
source /ros_ws/devel/setup.bash
echo "[record] start"
rosbag record /cloud_registered /Odometry -O '"$BAG_OUTPUT_CONTAINER/$RECORDED_BAG_NAME"'
echo "[record] exit"
'\'' C-m

    # ---------- PANEL 3: rosbag play ----------
    tmux split-window -h -t '"$TMUX_SESSION"'
    tmux send-keys -t '"$TMUX_SESSION"' '\''sleep 5
source /opt/ros/noetic/setup.bash
source /ros_ws/devel/setup.bash
echo "[play] start"
rosbag play '"$DATASET_CONTAINER_PATHS_STR"' --clock; tmux wait-for -S BAG_DONE;
echo "[play] done"
'\'' C-m

    # ---------- PANEL 4: controller ----------
    tmux new-window -t '"$TMUX_SESSION"' -n control '\''
source /opt/ros/noetic/setup.bash
source /ros_ws/devel/setup.bash
echo "[control] waiting for play end"
tmux wait-for BAG_DONE
echo "[control] stop record"
tmux send-keys -t '"$TMUX_SESSION"'.1 C-c

sleep 5
rosnode kill -a

sleep 7
pkill -f ros || true
'\''

    tmux attach -t '"$TMUX_SESSION"'
  '

docker run -it --rm \
  --network host \
  -e DISPLAY="$DISPLAY" \
  -e ROS_HOME=/tmp/.ros \
  -u 1000:1000 \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v "$BAG_OUTPUT_HOST":"$BAG_OUTPUT_CONTAINER" \
  "$IMAGE_NAME" \
  /bin/bash -c "
    set -e
    source /opt/ros/noetic/setup.bash
    source /ros_ws/devel/setup.bash
    rosrun fast-lio-to-hdmapping listener \
      \"$BAG_OUTPUT_CONTAINER/$RECORDED_BAG_NAME\" \
      \"$BAG_OUTPUT_CONTAINER/$HDMAPPING_OUT_NAME-fast-lio\"
  "

echo "=== DONE ==="
