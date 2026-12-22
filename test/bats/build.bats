# Each test starts from a clone of the current commit as git clone gives it to anyone: no submodules, no vcpkg
setup() {
	load helpers
	git clone --quiet "$REPO_ROOT" "$BATS_TEST_TMPDIR/clone"
	cd "$BATS_TEST_TMPDIR/clone"
}

# Slow because make downloads the submodules; CI does the whole build this way
# bats test_tags=slow
@test "make knows how to get everything a plain clone lacks" {
	unset VCPKG_TOOLCHAIN_PATH
	run make --dry-run
	[ "$status" -eq 0 ]
	[ -f duckdb/CMakeLists.txt ]
	[[ "$output" == *"scripts/setup-vcpkg.sh"* ]] || false
	[[ "$output" == *"-DCMAKE_TOOLCHAIN_FILE='$PWD/vcpkg/scripts/buildsystems/vcpkg.cmake'"* ]] || false
	release="$(git -C "$REPO_ROOT/duckdb" describe --tags --exact-match)"
	[[ "$output" == *"-DOVERRIDE_GIT_DESCRIBE=\"$release\""* ]]
}

@test "setup-vcpkg.sh names every missing tool before it downloads anything" {
	PATH=/nonexistent run "$BASH" scripts/setup-vcpkg.sh
	[ "$status" -eq 1 ]
	[ "$output" = "Install these first: cmake curl pkg-config tar unzip zip" ]
}

@test "duckdb-release-tag.sh does not take this repository for a missing submodule" {
	run scripts/duckdb-release-tag.sh
	[ "$status" -ne 0 ]
	[[ "$output" == *"not a git repository: 'duckdb/.git'"* ]]
}

# Prints build-jobs.sh's answer for a Linux machine with $1 cores and $2 GiB of memory
build_jobs() {
	mkdir -p bin
	printf '#!/bin/sh\necho Linux\n' > bin/uname
	printf '#!/bin/sh\ncase $1 in _NPROCESSORS_ONLN) echo %d ;; _PHYS_PAGES) echo %d ;; PAGESIZE) echo 4096 ;; esac\n' \
		"$1" "$(($2 * 1024 ** 3 / 4096))" > bin/getconf
	chmod +x bin/uname bin/getconf
	PATH="$PWD/bin:$PATH" scripts/build-jobs.sh
}

@test "build-jobs.sh compiles on every core that has 2 GiB of memory" {
	[ "$(build_jobs 16 12)" -eq 6 ]
	[ "$(build_jobs 16 64)" -eq 16 ]
	[ "$(build_jobs 2 1)" -eq 1 ]
}

@test "build-jobs.sh reads this machine" {
	run scripts/build-jobs.sh
	[ "$status" -eq 0 ]
	[ "$output" -ge 1 ]
	[ "$output" -le "$(getconf _NPROCESSORS_ONLN)" ]
}

# Stands in for the extension-ci-tools submodule, at a commit other than the pinned one, with a Makefile that only
# prints the number of compile jobs
stub_submodule() {
	git submodule --quiet init
	git init --quiet extension-ci-tools
	mkdir extension-ci-tools/makefiles
	printf 'all:\n\t@echo jobs=$$CMAKE_BUILD_PARALLEL_LEVEL\n' > extension-ci-tools/makefiles/duckdb_extension.Makefile
	git -C extension-ci-tools add makefiles
	git -C extension-ci-tools -c user.name=test -c user.email=test@example.com commit --quiet -m stub
}

@test "make stops when it cannot tell how many compile jobs to run" {
	stub_submodule
	mkdir bin
	printf '#!/bin/sh\nexit 1\n' | tee bin/getconf > bin/sysctl
	chmod +x bin/getconf bin/sysctl
	PATH="$PWD/bin:$PATH" DUCKDB_VERSION=v0.0.0 GEN='' run make
	[ "$status" -ne 0 ]
	[[ "$output" == *"set CMAKE_BUILD_PARALLEL_LEVEL"* ]]
}

@test "make says when a submodule is not at the pinned commit" {
	stub_submodule
	DUCKDB_VERSION=v0.0.0 GEN='' run make
	[ "$status" -eq 0 ]
	[[ "$output" == *"git submodule update --depth 1"* ]]
}
