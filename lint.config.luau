--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				"tools/specification-policy.luau",
				".lpm/verify@cd0632f1d83278839f3ddf01ba5dfcd92111bf38/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@cd0632f1d83278839f3ddf01ba5dfcd92111bf38/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@cd0632f1d83278839f3ddf01ba5dfcd92111bf38/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@cd0632f1d83278839f3ddf01ba5dfcd92111bf38/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@cd0632f1d83278839f3ddf01ba5dfcd92111bf38/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
				global_table_usage = { options = { allow = { "tests/harness/init.luau" } } },
				global_function_in_scope = { off = true },
				unused_variable = { off = true },
			},
		},
	},
}
