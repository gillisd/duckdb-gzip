# Each test starts from a clone of the current commit as git clone gives it to anyone: no submodules, no vcpkg
setup() {
	load helpers
	git clone --quiet "$REPO_ROOT" "$BATS_TEST_TMPDIR/clone"
	cd "$BATS_TEST_TMPDIR/clone"
}

# Slow because make downloads the submodules; CI does the whole build this way
# bats test_tags=slow
@test "make sets up everything a plain clone lacks" {
	unset VCPKG_TOOLCHAIN_PATH
	run make --dry-run
	[ "$status" -eq 0 ]
	[ -f duckdb/CMakeLists.txt ]
	[[ "$output" == *"scripts/setup-vcpkg.sh"* ]]
	[[ "$output" == *"-DCMAKE_TOOLCHAIN_FILE='$PWD/vcpkg/scripts/buildsystems/vcpkg.cmake'"* ]]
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
