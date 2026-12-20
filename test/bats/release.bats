setup() { load helpers; }

@test "description.yml pins the vcpkg commit that vcpkg.json builds with" {
	baseline="$(cd "$REPO_ROOT" && scripts/vcpkg-baseline.sh)"
	run grep -Fx "  vcpkg_commit: \"$baseline\"" "$REPO_ROOT/description.yml"
	[ "$status" -eq 0 ]
}
