# FAST-LIO to HDMapping simplified instruction

## Step 1 (prepare data)
Download the dataset `reg-1.bag` by clicking [link](https://cloud.cylab.be/public.php/dav/files/7PgyjbM2CBcakN5/reg-1.bag) (it is part of [Bunker DVI Dataset](https://charleshamesse.github.io/bunker-dvi-dataset)).

File 'reg-1.bag' is an input for further calculations.
It should be located in '~/hdmapping-benchmark/data'.


## Step 2 (clone)
```shell
mkdir -p ~/hdmapping-benchmark
cd ~/hdmapping-benchmark
git clone https://github.com/MapsHD/benchmark-FAST-LIO-to-HDMapping --recursive
cd benchmark-FAST-LIO-to-HDMapping
git checkout Bunker-DVI-Dataset-reg-1
```
(`--recursive` is required - it pulls in the pinned `src/FAST_LIO` submodule the Docker build patches, see "Hesai PandarQT64 support" below.)

## Step 3 (run docker, file 'reg-1.bag' should be in '~/hdmapping-benchmark/data')
```shell
cd ~/hdmapping-benchmark/benchmark-FAST-LIO-to-HDMapping
chmod +x docker_session_run-ros1-fast-lio.sh 
cd ~/hdmapping-benchmark/data
~/hdmapping-benchmark/benchmark-FAST-LIO-to-HDMapping/docker_session_run-ros1-fast-lio.sh reg-1.bag .
```
The script builds the `fast-lio_noetic` image itself the first time it's needed - there's no
separate `docker build` step. Useful flags/env vars:
```shell
# build (or rebuild) the image only, without processing a bag
./docker_session_run-ros1-fast-lio.sh --build
REBUILD=1 ./docker_session_run-ros1-fast-lio.sh --build   # force a rebuild

# reg-1.bag was recorded with a Livox Mid-360, not the Pandar sensor the default
# launch file (mapping_pandarqt64.launch) targets - override both when running it:
LAUNCH_PKG=fast_lio LAUNCH_FILE=mapping_mid360.launch \
  ./docker_session_run-ros1-fast-lio.sh reg-1.bag .
```

### Multi-file (split) bag sequences
`rosbag record --split` (and some datasets, e.g. Oxford Spire) produce a recording as several
`.bag` files instead of one. `docker_session_run-ros1-fast-lio.sh` accepts more than one bag
positional argument - or a single directory of bags - and plays them back merged in timestamp
order (via `rosbag play file1.bag file2.bag ...`, which does the merging):
```shell
# explicit list, any order
./docker_session_run-ros1-fast-lio.sh part_0.bag part_1.bag part_2.bag <output_dir>

# or point it at the directory holding all the parts
./docker_session_run-ros1-fast-lio.sh /path/to/dir_with_bags/ <output_dir>
```
Either way this still produces one continuous SLAM recording and one HDMapping session - the
FAST-LIO/conversion steps don't need to know the input was split.

## Hesai PandarQT64 support
`src/fast-lio-to-hdmapping/config/pandarqt64.yaml` and
`src/fast-lio-to-hdmapping/launch/mapping_pandarqt64.launch` (the default launch file) target a
Hesai PandarQT64 + Alphasense IMU rig. FAST_LIO doesn't understand the Hesai point layout out of
the box, so `patches/fast_lio_hesai_support.patch` adds a `HESAI` lidar type and a
`hesai_handler` to the pinned `src/FAST_LIO` submodule - it derives each point's time offset from
Hesai's real per-point absolute timestamp field, not a fabricated yaw-based estimate. The Docker
build applies this patch automatically (see the Dockerfile); the submodule itself is left
untouched so its pinned revision stays reproducible.

Running the manual (non-Docker) route against a Pandar bag requires applying the same patch
before `catkin_make`:
```shell
cd /test_ws/src/FAST-LIO-to-HDMapping   # or wherever this repo was cloned
cd src/FAST_LIO && patch -p1 < ../../patches/fast_lio_hesai_support.patch && cd ../..
```
The LiDAR→IMU extrinsic in `pandarqt64.yaml` is a placeholder identity matrix - replace
`extrinsic_T`/`extrinsic_R` with the real rig calibration before reporting any benchmark numbers
from it.

## Step 4 (Open and visualize data)
Expected data should appear in ~/hdmapping-benchmark/data/output_hdmapping-loam
Use tool [multi_view_tls_registration_step_2](https://github.com/MapsHD/HDMapping) to open session.json from ~/hdmapping-benchmark/data/output_hdmapping-FAST-LIO.

You should see following data in folder '~/hdmapping-benchmark/data/output_hdmapping-FAST-LIO'

lio_initial_poses.reg

poses.reg

scan_lio_*.laz

session.json

trajectory_lio_*.csv

## Movie
[[movie]](https://youtu.be/ENlaQTtOXEM)

## Contact email
januszbedkowski@gmail.com