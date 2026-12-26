%Doctor.Config{
  # Each function there has the `@spec` of the library function that it stands for.
  ignore_modules: [Sequent.Models],
  ignore_paths: [~r(^test/)],
  exception_moduledoc_required: true,
  failed: false,
  min_module_doc_coverage: 100,
  min_module_spec_coverage: 100,
  min_overall_doc_coverage: 100,
  min_overall_moduledoc_coverage: 100,
  min_overall_spec_coverage: 100,
  raise: true,
  reporter: Doctor.Reporters.Summary,
  struct_type_spec_required: true,
  umbrella: false
}
