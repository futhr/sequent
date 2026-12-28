defmodule Sequent.Extension do
  @moduledoc """
  Publishes a package's model bindings and optional provider modules.

      defmodule GeometryPack do
        use Sequent.Extension,
          models: [{&Geo.distance/2, &GeoModel.distance/2}],
          decision_model: MyClassifier
      end

  Put `[extensions: [GeometryPack]]` in `.sequent.exs`. Sequent reads
  the compiled manifest without calling the package. A proof that relies
  on a model remains conditional on that model. Providers are for the host
  to call explicitly. Neither checking a law nor reading a manifest makes
  an inference request.

  A package can also export ordinary macros that declare laws, or implement
  `Sequent.Tactic`. Import those in the module that owns the law so the
  reviewer can see which claims and steps the project selected.
  """

  @providers [:decision_model, :proof_advisor, :estimator]

  @type manifest :: %{
          required(:models) => [{mfa(), mfa()}],
          optional(:decision_model) => module(),
          optional(:proof_advisor) => module(),
          optional(:estimator) => module()
        }

  @doc false
  defmacro __using__(options) do
    quote do
      Module.register_attribute(__MODULE__, :sequent_extension, persist: true)
      @sequent_extension {:v1, Sequent.Extension.declare!(unquote(options))}
    end
  end

  @doc false
  @spec declare!(keyword()) :: manifest()
  def declare!(options) do
    options = Keyword.validate!(options, [:models | @providers])
    bindings = Enum.map(Keyword.get(options, :models, []), &binding_pair/1)
    manifest = Map.put(Map.new(options), :models, bindings)
    unless valid?(manifest), do: raise(ArgumentError, "Invalid Sequent extension declaration")
    manifest
  end

  defp binding_pair({source, model}), do: {capture(source), capture(model)}
  defp binding_pair(_), do: raise(ArgumentError, "Expected two function captures")

  defp capture(fun) when is_function(fun) do
    if Function.info(fun, :type) != {:type, :external},
      do: raise(ArgumentError, "Use a named public function capture")

    {:module, mod} = Function.info(fun, :module)
    {:name, name} = Function.info(fun, :name)
    {:arity, arity} = Function.info(fun, :arity)
    {mod, name, arity}
  end

  defp capture(_), do: raise(ArgumentError, "Use a named public function capture")

  @doc "Reads an installed manifest. Returns an error for an unavailable or incompatible package."
  @spec read(module()) :: {:ok, manifest()} | {:error, String.t()}
  def read(module) do
    case :code.get_object_code(module) do
      {^module, binary, _} -> read(module, binary)
      :error -> {:error, "Cannot find the compiled extension #{inspect(module)}."}
    end
  end

  @doc false
  @spec read(module(), binary()) :: {:ok, manifest()} | {:error, String.t()}
  def read(module, binary) do
    with {:ok, {^module, [attributes: attrs]}} <- :beam_lib.chunks(binary, [:attributes]),
         [{:v1, manifest}] <- attrs[:sequent_extension],
         true <- valid?(manifest) do
      {:ok, manifest}
    else
      _ -> {:error, "Invalid or missing Sequent extension manifest in #{inspect(module)}."}
    end
  end

  defp valid?(%{models: bindings} = manifest)
       when is_list(bindings) and length(bindings) <= 256 do
    Enum.all?(bindings, &same_arity?/1) and
      Enum.all?(Map.to_list(Map.delete(manifest, :models)), fn {key, mod} ->
        key in @providers and is_atom(mod) and mod not in [nil, true, false]
      end)
  end

  defp valid?(_), do: false

  defp same_arity?({{a, x, n}, {b, y, n}}),
    do: is_atom(a) and is_atom(x) and is_atom(b) and is_atom(y) and is_integer(n) and n in 0..255

  defp same_arity?(_), do: false
end
