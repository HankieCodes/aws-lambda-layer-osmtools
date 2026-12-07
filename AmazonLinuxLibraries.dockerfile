FROM --platform=linux/amd64 amazonlinux:2023

ARG NODE_VERSION="24.23.0"
ARG OSRM_VERSION="26.10.0"
ARG TILEMAKER_VERSION="3.2.0"
ARG MAPNIK_VERSION="4.4.0"
# OSRM 26.x requires CMake policies newer than Amazon Linux 2023's 3.22.
ARG CMAKE_VERSION="3.31.6"
# OSRM 26.x resolves its dependencies through vcpkg manifest mode. Keep this in
# sync with vcpkg-configuration.json's pinned baseline in the OSRM source.
ARG VCPKG_COMMIT="d015e31e90838a4c9dfa3eed45979bc70d9357fc"

RUN yum -y install libxml2-devel bzip2-devel boost-devel libzip-devel \
      lua.x86_64 lua-devel.x86_64 luajit.x86_64 luajit-devel.x86_64 \
      expat expat-devel sqlite-devel libatomic bzip2 diffutils binutils \
      gcc14 gcc14-c++ lz4-devel \
      autoconf automake libtool m4 perl perl-Data-Dumper \
      git wget tar xz gzip zip unzip \
      ninja-build pkgconf-pkg-config patch which findutils procps-ng

# Make GCC 14 the default compiler so vcpkg builds every dependency with it.
RUN update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc14-gcc 100 && \
    update-alternatives --install /usr/bin/g++ g++ /usr/bin/gcc14-g++ 100 && \
    update-alternatives --install /usr/bin/cc cc /usr/bin/gcc14-cc 100 && \
    update-alternatives --install /usr/bin/c++ c++ /usr/bin/gcc14-c++ 100 && \
    gcc --version && \
    g++ --version

# OSRM 26.x uses CMake features from 3.27+; install a current CMake ahead of the
# distro one and expose it through /usr/local/bin (first on PATH).
RUN wget -q "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz" -O cmake.tgz && \
    mkdir -p /opt/cmake && \
    tar -xf cmake.tgz -C /opt/cmake --strip-components=1 && \
    rm cmake.tgz && \
    ln -sf /opt/cmake/bin/cmake /usr/local/bin/cmake && \
    ln -sf /opt/cmake/bin/ctest /usr/local/bin/ctest && \
    ln -sf /opt/cmake/bin/cpack /usr/local/bin/cpack && \
    cmake --version

# vcpkg supplies OSRM's dependency set (Boost >= 1.83, TBB, Lua, flatbuffers,
# sol2, gauche, libarchive, ...) which Amazon Linux 2023 does not package.
ENV VCPKG_ROOT=/vcpkg \
    VCPKG_FORCE_SYSTEM_BINARIES=1
RUN git clone --quiet https://github.com/microsoft/vcpkg.git ${VCPKG_ROOT} && \
    cd ${VCPKG_ROOT} && \
    git checkout --quiet ${VCPKG_COMMIT} && \
    ./bootstrap-vcpkg.sh -disableMetrics

WORKDIR /home

RUN wget "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" -O node.tgz
RUN tar -xf node.tgz && \
    ls node-v${NODE_VERSION}-linux-x64 && \
    cp -a node-v${NODE_VERSION}-linux-x64/bin/. /usr/local/bin && \
    cp -a node-v${NODE_VERSION}-linux-x64/include/. /usr/local/include && \
    cp -a node-v${NODE_VERSION}-linux-x64/lib/. /usr/local/lib && \
    cp -a node-v${NODE_VERSION}-linux-x64/share/. /usr/local/share && \
    export PATH="$PATH:/usr/local/bin" && \
    node -v

RUN wget "https://github.com/Project-OSRM/osrm-backend/archive/refs/tags/v${OSRM_VERSION}.tar.gz" -O osrm.tgz
# Resolve and build OSRM's vcpkg manifest once, so source/build failures below do
# not repeat the (expensive) dependency build.
RUN tar -xf osrm.tgz && \
    cd osrm-backend-${OSRM_VERSION} && \
    ${VCPKG_ROOT}/vcpkg install \
      --x-manifest-root=. \
      --x-install-root=build/vcpkg_installed \
      --triplet=x64-linux \
      --clean-buildtrees-after-build \
      --no-print-usage
RUN cd osrm-backend-${OSRM_VERSION} && \
    npm install --ignore-scripts && \
    mkdir -p build && \
    cd build && \
    cmake .. \
      -G Ninja \
      -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
      -DVCPKG_TARGET_TRIPLET=x64-linux \
      -DVCPKG_MANIFEST_INSTALL=OFF \
      -DVCPKG_INSTALLED_DIR=/home/osrm-backend-${OSRM_VERSION}/build/vcpkg_installed \
      -DCMAKE_C_COMPILER=/usr/bin/gcc14-cc \
      -DCMAKE_CXX_COMPILER=/usr/bin/gcc14-g++ \
      -DCMAKE_BUILD_TYPE=Release \
      -DENABLE_NODE_BINDINGS=On \
      -DCMAKE_CXX_FLAGS="-Wno-array-bounds -Wno-uninitialized -Wno-stringop-overflow" && \
    cmake --build . -j4

RUN wget "https://github.com/osmcode/osmium-tool/archive/refs/tags/v1.18.0.tar.gz" -O osmium.tgz
RUN wget "https://github.com/osmcode/libosmium/archive/refs/tags/v2.22.0.tar.gz" -O libosmium.tgz
RUN wget "https://github.com/mapbox/protozero/archive/refs/tags/v1.8.0.tar.gz" -O protozero.tgz
RUN yum install -y lz4-devel
RUN tar -xf protozero.tgz && \
    cd protozero-1.8.0 && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ cmake .. -DBUILD_TESTING=OFF && \
    make && \
    make install
RUN tar -xf libosmium.tgz && \
    cd libosmium-2.22.0 && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ cmake .. -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF && \
    make && \
    make install
RUN wget "https://github.com/nlohmann/json/archive/refs/tags/v3.12.0.tar.gz" -O nlohmann_json.tgz
RUN tar -xf nlohmann_json.tgz && \
    cd json-3.12.0 && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ cmake .. -DJSON_BuildTests=OFF && \
    make && \
    make install
RUN tar -xf osmium.tgz && \
    cd osmium-tool-1.18.0 && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ cmake .. -DBUILD_TESTING=OFF && \
    cmake --build .

RUN wget "https://github.com/OSGeo/shapelib/releases/download/v1.6.1/shapelib-1.6.1.tar.gz" -O shapelib.tgz
RUN wget "https://github.com/systemed/tilemaker/archive/refs/tags/v${TILEMAKER_VERSION}.tar.gz" -O tilemaker.tgz
RUN tar -xf shapelib.tgz && \
    cd shapelib-1.6.1 && \
    CXX=gcc14-g++ ./configure && \
    make && \
    make install
RUN wget "https://github.com/Tencent/rapidjson/archive/refs/heads/master.zip" -O rapidjson.zip
RUN unzip rapidjson.zip && \
    cd rapidjson-master && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ CC=gcc14-cc cmake .. -DRAPIDJSON_BUILD_DOC=OFF -DRAPIDJSON_BUILD_EXAMPLES=OFF -DRAPIDJSON_BUILD_TESTS=OFF && \
    cmake --build . && \
    cmake --install .
RUN tar -xf tilemaker.tgz && \
    cd tilemaker-${TILEMAKER_VERSION} && \
    mkdir build && \
    cd build && \
    CXX=gcc14-g++ CC=gcc14-cc cmake .. && \
    cmake --build .

RUN mkdir -p /home/export/bin /home/export/lib && \
    printf '%s\n' \
      '#!/bin/sh' \
      '# Put the layer-provided GCC 14 libstdc++ ahead of the runtime copy.' \
      'export LD_LIBRARY_PATH="/opt/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      'exec "$@"' \
      > /home/export/bin/osmtools-exec-wrapper && \
    chmod 0755 /home/export/bin/osmtools-exec-wrapper && \
    cp -L /usr/lib64/libstdc++.so.6 /home/export/lib/libstdc++.so.6 && \
    cp /usr/lib64/libboost_program_options.so.1.75.0 /home/export/lib/ && \
    cp /usr/lib64/libboost_system.so.1.75.0 /home/export/lib/ && \
    cp /usr/lib64/libboost_iostreams.so.1.75.0 /home/export/lib/ && \
    cp /usr/lib64/libboost_regex.so.1.75.0 /home/export/lib/ && \
    cp /usr/lib64/libicudata.so.67 /home/export/lib/ && \
    cp /usr/lib64/libicui18n.so.67 /home/export/lib/ && \
    cp /usr/lib64/libicuuc.so.67 /home/export/lib/ && \
    cp /usr/lib64/liblua-5.4.so /home/export/lib/ && \
    cp /usr/lib64/libexpat.so.1 /home/export/lib/ && \
    cd /home/export && \
    zip -r /home/aws-lambda-layer-osmtools-base.zip . && \
    rm -rf /home/export

# Export the OSRM CLI tools and npm package. The binding directory ships the
# same CLI binaries the npm package carries; since they are served from /opt/bin,
# delete the duplicates and strip all remaining binaries to keep the layer small.
RUN cd osrm-backend-${OSRM_VERSION} && \
    mkdir -p /home/export/nodejs/node_modules/@project-osrm/osrm/lib && \
    cp package.json /home/export/nodejs/node_modules/@project-osrm/osrm/ && \
    cp package-lock.json /home/export/nodejs/node_modules/@project-osrm/osrm/ && \
    cp lib/index.js /home/export/nodejs/node_modules/@project-osrm/osrm/lib/index.js && \
    cp -r lib/binding_napi_v8 /home/export/nodejs/node_modules/@project-osrm/osrm/lib && \
    rm -f /home/export/nodejs/node_modules/@project-osrm/osrm/lib/binding_napi_v8/osrm-* && \
    mkdir -p /home/export/bin && \
    cp build/osrm-extract /home/export/bin/ && \
    cp build/osrm-partition /home/export/bin/ && \
    cp build/osrm-customize /home/export/bin/ && \
    cp build/osrm-routed /home/export/bin/ && \
    cp build/osrm-datastore /home/export/bin/ && \
    cp build/osrm-contract /home/export/bin/ && \
    cp build/osrm-components /home/export/bin/ && \
    strip --strip-all /home/export/bin/osrm-* \
      /home/export/nodejs/node_modules/@project-osrm/osrm/lib/binding_napi_v8/node_osrm.node && \
    cd /home/export && \
    zip -r /home/aws-lambda-layer-osmtools-osrm.zip . && \
    rm -rf /home/export

RUN mkdir -p /home/export/bin && \
    cd tilemaker-${TILEMAKER_VERSION} && \
    cp build/tilemaker /home/export/bin/tilemaker && \
    strip --strip-all /home/export/bin/tilemaker && \
    mkdir -p /home/export/lib && \
    cp /usr/local/lib/libshp.so.4 /home/export/lib/ && \
    cp /usr/lib64/libsqlite3.so.0 /home/export/lib/ && \
    cp /usr/lib64/libboost_filesystem.so.1.75.0 /home/export/lib/ && \
    cp /usr/lib64/libatomic.so.1 /home/export/lib/ && \
    cd /home/export && \
    zip -r /home/aws-lambda-layer-osmtools-tilemaker.zip . && \
    rm -rf /home/export

RUN mkdir -p /home/export/bin && \
    cd osmium-tool-1.18.0 && \
    cp build/src/osmium /home/export/bin/osmium && \
    strip --strip-all /home/export/bin/osmium && \
    mkdir -p /home/export/lib && \
    cp /usr/lib64/liblz4.so.1 /home/export/lib/ && \
    cd /home/export && \
    zip -r /home/aws-lambda-layer-osmtools-osmium.zip . && \
    rm -rf /home/export
