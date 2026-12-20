setup() { load helpers; }

@test "description.yml pins the vcpkg commit that vcpkg.json builds with" {
	baseline="$(cd "$REPO_ROOT" && scripts/vcpkg-baseline.sh)"
	run grep -Fx "  vcpkg_commit: \"$baseline\"" "$REPO_ROOT/description.yml"
	[ "$status" -eq 0 ]
}

@test "description.yml's hello_world runs as written" {
	hello_world="$(sed -n '/^  hello_world: |$/,/^  [a-z_]*:/{/^    /s/^    //p;}' "$REPO_ROOT/description.yml")"
	[ -n "$hello_world" ]
	cd "$BATS_TEST_TMPDIR"
	FIXTURE=/dev/null run sql "$hello_world"
	[ "$status" -eq 0 ]
	# read_blob returns no rows, rather than an error, for a file that is not there
	[[ "$output" == *'notes.txt.gz,"line one'* ]]
}
