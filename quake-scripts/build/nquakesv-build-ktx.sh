#!/bin/bash
# force=1 to skip revision check

gitrepo="https://github.com/QW-Group/ktx.git"
gitbranch="master"

#where our custom cflags/ldflags exists
. /etc/profile
export CFLAGS+=" -march=native "

nquakesv_home="$HOME/nquakesv"

function check_deps() {
	deps="git quakestat make gcc cmake"
	missing=""
	for dep in $deps;do
		if ! hash $dep >/dev/null 2>&1;then
			missing+=" $dep"
		fi
	done
	if [ ! -z "$missing" ];then
		echo "missing dep(s) $missing"
		return 1
	else
		return 0
	fi
}

check_deps
if [ $? -ne 0 ];then
	if hash apt-get 2>/dev/null;then
		echo "attempting to install necessary programs via sudo apt-get..."
		sudo apt-get -qy install git qstat make gcc cmake
		check_deps
		if [ $? -ne 0 ];then
			echo "couldn't find necessary programes, bailing out."
			exit 2
		fi
	else
		echo "missing dependencies and couldn't find package manager to install them, bailing out."
		exit 3
	fi
fi

#check current remote revision
remotehead=$(git ls-remote "$gitrepo" $gitbranch|head -1|awk '{print $1}'|cut -c1-6)

if [ -z "$remotehead" ];then
	echo "couldn't retrieve remote head"
	exit 1
fi

if [ "$force" != "1" ];then
	#check whether or not we need to proceed
	for bin in "${nquakesv_home}/ktx/"qwprogs-*-??????.so;do
		temprev=$(echo "$bin"|awk -F'[.-]' '{print $(NF-1)}')
		if [ "$temprev" = "$remotehead" ];then
			echo "revision already built, exiting."
			exit 0
		fi
	done
fi

if [ ! -d "$nquakesv_home/build/ktx" ];then
	mkdir -p "$nquakesv_home/build"
	echo "cloning repo..."
	git clone $gitrepo "$nquakesv_home/build/ktx" >/dev/null 2>&1
	force=1
fi

cd "$nquakesv_home/build/ktx"


echo "resetting git repo..."
git remote set-url origin "$gitrepo" >/dev/null 2>&1
git fetch --all >/dev/null 2>&1
git clean -qfdx >/dev/null 2>&1
git reset --hard >/dev/null 2>&1
git checkout $gitbranch >/dev/null 2>&1
git submodule update --init --recursive --remote >/dev/null 2>&1
git reset --hard origin/$gitbranch >/dev/null 2>&1
git clean -qfdx >/dev/null 2>&1
git config pull.rebase false >/dev/null 2>&1

if [ "$force" != "1" ];then
	echo "updating git repo..."
	output=$(git pull --no-commit 2>&1)
	if [ $? -ne 0 ];then
		echo "failed to update git, bailing out."
		echo "git pull output: $output"
		exit 2
	fi
fi

set -e

VERSION=$(sed -n 's/.*MOD_VERSION.*"\(.*\)".*/\1/p' include/g_local.h)
REVISION=$(git log -n 1|head -1|awk '{print $2}'|cut -c1-6)

echo "configuring source..."
if [ -f ./CMakeLists.txt ];then
	mkdir -p build
	cd build
	cmake .. -DKTX_DEPS_DIR="$nquakesv_home/build/ktx-deps" >/dev/null 2>&1
	TARGETBUILD=
else
	chmod +x configure
	./configure >/dev/null 2>&1
	TARGETBUILD=build-dlbots
fi

##wait until all ports are empty
declare -A dirtyports
while [ 1 ];do
	if [ ${#dirtyports[@]} -ne 0 ];then
		clean=1
		for key in "${!dirtyports[@]}";do
			if [ "${dirtyports[$key]}" = 1 ];then
				echo "client(s) connected to port $key, waiting."
				clean=0         
				sleep 5
			fi
		done
		if [ $clean -eq 1 ];then
			break
		fi
	fi
	for portfile in $HOME/.nquakesv/ports/*;do
		port=$(basename $portfile)
		clients=$(quakestat -raw ',' -qws localhost:$port -P -nh|grep -a -v '^$'|wc -l)
		if [ $clients -lt 2 ];then
			dirtyports[$port]=0
		else
			dirtyports[$port]=1
		fi
		sleep 1
	done
done 

echo "building..."

nice make -j3 $TARGETBUILD >/dev/null 2>&1 && \
	cp qwprogs.so "$nquakesv_home/ktx/qwprogs-${VERSION}-${REVISION}.so" && \
	strip "$nquakesv_home/ktx/qwprogs-${VERSION}-${REVISION}.so" && \
	ln -sf "qwprogs-${VERSION}-${REVISION}.so" "$nquakesv_home/ktx/qwprogs.so" && \
	cp csprogs.dat "$nquakesv_home/ktx/csprogs-${VERSION}-${REVISION}.dat" && \
	ln -sf "csprogs-${VERSION}-${REVISION}.dat" "$nquakesv_home/ktx/csprogs.dat"

echo "complete."
