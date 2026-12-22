#!/bin/bash
# force=1 to skip revision check

gitrepo="https://github.com/QW-Group/ezquake-source.git"
gitbranch="master"

#where our custom cflags/ldflags exists
. /etc/profile
export CFLAGS+=" -march=native "

nquakesv_home="$HOME/nquakesv"

function check_deps() {
	deps="git pkill quakestat gcc pkg-config cmake ninja"
	libs="minizip libpcre2-8 libcurl zlib"
	missing=""
	for dep in $deps;do
		if ! hash $dep >/dev/null 2>&1;then
			missing+=" $dep"
		fi
	done
	for lib in $libs;do
		if ! pkg-config --exists $lib >/dev/null 2>&1;then
			missing+=" $lib"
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
		sudo apt-get -qy install git procps qstat gcc pkg-config cmake ninja-build libminizip-dev libpcre2-dev libcurl4-openssl-dev zlib1g-dev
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
	for bin in "${nquakesv_home}/"ezquakesv-*-??????;do
		temprev=$(echo "$bin"|awk -F'[.-]' '{print $NF}')
		if [ "$temprev" = "$remotehead" ];then
			echo "revision already built, exiting."
			exit 0
		fi
	done
fi

if [ ! -d "$nquakesv_home/build/ezquake-source" ];then
	mkdir -p "$nquakesv_home/build"
	echo "cloning repo..."
	git clone $gitrepo "$nquakesv_home/build/ezquake-source" >/dev/null 2>&1
	force=1
fi

cd "$nquakesv_home/build/ezquake-source"

echo "resetting git repo..."
git remote set-url origin "$gitrepo" >/dev/null 2>&1
git fetch --all >/dev/null 2>&1
git clean -qfdx >/dev/null 2>&1
git reset --hard >/dev/null 2>&1
git checkout $gitbranch >/dev/null 2>&1
git submodule update --init src/qwprot >/dev/null 2>&1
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

VERSION=$(sed -n 's/.*VERSION_NUMBER.*"\(.*\)".*/\1/p' src/version.h)
REVISION=$(git log -n 1|head -1|awk '{print $2}'|cut -c1-6)

echo "configuring source..."
cmake --preset server-only -DGIT_SUBMODULE=OFF >/dev/null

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

nice cmake --build --preset server-only-release --parallel 3 >/dev/null 2>&1 && \
	(pkill -f "ezquakesv -port"||true);sleep 1;(pkill -9 -f "ezquakesv -port"||true) >/dev/null 2>&1 ; \
	cp build-server-only/Release/ezquakesv "$nquakesv_home/ezquakesv-${VERSION}-${REVISION}" && \
	strip "$nquakesv_home/ezquakesv-${VERSION}-${REVISION}" && \
	ln -sf "ezquakesv-${VERSION}-${REVISION}" "$nquakesv_home/ezquakesv"

echo "complete."
