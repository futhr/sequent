defmodule Sequent.Returning do
  @moduledoc """
  Library functions that are known to return.

  A `@spec` says what a function gives back if it returns. It does not say that it returns: `String.to_integer/1` takes any
  text and raises for most of them. For the functions here somebody looked, and each of them returns for all arguments
  that fit.

  Like the lists in `Sequent.Library`, this is part of what a proof relies on. So a function is only added when

    * it takes no function, and nothing that may be a struct with code of its own, such as an `Enumerable.t()`. A `MapSet.t()` is
      left out as well, because by its type it can have anything inside;
    * no value of its types is an exception. Texts may be broken, numbers may be large, and lists may be empty;
    * the tests agree. They call each function with random and with odd arguments, on every version of Elixir that is supported.

  A function that is missing costs a condition in an answer, such as "if `String.bag_distance/2` returns". It cannot make a false one.
  """

  # The `@spec` of the library is enough.
  @specs %{
    Base => [
      decode16: 2,
      decode32: 2,
      decode64: 2,
      encode16: 2,
      encode32: 2,
      encode64: 2,
      hex_decode32: 2,
      hex_encode32: 2,
      url_decode64: 2,
      url_encode64: 2
    ],
    Calendar.ISO => [
      parse_date: 1,
      parse_duration: 1,
      parse_naive_datetime: 1,
      parse_time: 1,
      parse_utc_datetime: 1
    ],
    Float => [ceil: 2, floor: 2, parse: 1, ratio: 1, round: 2],
    Integer => [gcd: 2, parse: 2, to_charlist: 2, to_string: 2],
    Keyword => [
      delete: 2,
      delete_first: 2,
      get_values: 2,
      keyword?: 1,
      merge: 2,
      pop: 3,
      pop_first: 3,
      put: 3,
      replace: 3
    ],
    List => [
      delete_at: 2,
      first: 2,
      insert_at: 3,
      last: 2,
      pop_at: 3,
      replace_at: 3
    ],
    Map => [from_keys: 2, keys: 1, to_list: 1, values: 1],
    String => [
      at: 2,
      byte_slice: 3,
      capitalize: 2,
      codepoints: 1,
      downcase: 2,
      equivalent?: 2,
      first: 1,
      graphemes: 1,
      last: 1,
      length: 1,
      next_codepoint: 1,
      next_grapheme: 1,
      printable?: 2,
      reverse: 1,
      slice: 3,
      split: 1,
      split_at: 2,
      trim: 1,
      trim_leading: 1,
      trim_trailing: 1,
      upcase: 2,
      valid?: 2
    ],
    URI => [encode_www_form: 1, parse: 1],
    Version => [parse: 1],
    :application => [get_env: 2, get_env: 3],
    :binary => [bin_to_list: 1, copy: 1, decode_unsigned: 1, encode_hex: 1, encode_unsigned: 1],
    :erlang => [
      band: 2,
      bit_size: 1,
      bnot: 1,
      bor: 2,
      bxor: 2,
      erase: 1,
      get: 1,
      make_ref: 0,
      monotonic_time: 0,
      node: 0,
      phash2: 1,
      put: 2,
      self: 0,
      system_time: 0,
      term_to_binary: 1,
      unique_integer: 0,
      whereis: 1
    ],
    :lists => [
      append: 1,
      append: 2,
      droplast: 1,
      last: 1,
      max: 1,
      min: 1,
      sort: 1,
      sublist: 2,
      usort: 1
    ],
    :maps => [from_keys: 2, from_list: 1, keys: 1, values: 1],
    :persistent_term => [get: 2]
  }

  @any {:type, 0, :term, []}
  @atom {:type, 0, :atom, []}
  @binary {:type, 0, :binary, []}
  @boolean {:type, 0, :boolean, []}
  @float {:type, 0, :float, []}
  @integer {:type, 0, :integer, []}
  @length {:type, 0, :non_neg_integer, []}
  @list {:type, 0, :list, []}
  @lists {:type, 0, :list, [@list]}
  @pid {:type, 0, :pid, []}
  @positive {:type, 0, :pos_integer, []}
  @reference {:type, 0, :reference, []}
  @some_text {:type, 0, :nonempty_binary, []}
  @unit {:type, 0, :union,
         for(unit <- ~w[second millisecond microsecond nanosecond]a, do: {:atom, 0, unit})}

  @integers {:type, 0, :list, [@integer]}
  @texts {:type, 0, :list, [@binary]}

  # What the library does not say in a `@spec`: which values are always accepted, and that integers add up to an integer.
  @signatures %{
    {Enum, :at, 3} => {[@list, @integer, @any], @any, %{}},
    {Enum, :chunk_every, 2} => {[@list, @positive], @lists, %{}},
    {Enum, :chunk_every, 4} => {[@list, @positive, @positive, @list], @lists, %{}},
    {Enum, :concat, 1} => {[@lists], @list, %{}},
    {Enum, :concat, 2} => {[@list, @list], @list, %{}},
    {Enum, :drop, 2} => {[@list, @integer], @list, %{}},
    {Enum, :fetch, 2} => {[@list, @integer], @any, %{}},
    {Enum, :intersperse, 2} => {[@list, @any], @list, %{}},
    {Enum, :join, 1} => {[@texts], @binary, %{}},
    {Enum, :join, 2} => {[@texts, @binary], @binary, %{}},
    {Enum, :product, 1} => {[@integers], @integer, %{}},
    {Enum, :reverse, 2} => {[@list, @list], @list, %{}},
    {Enum, :slice, 3} => {[@list, @integer, @length], @list, %{}},
    {Enum, :split, 2} => {[@list, @integer], {:type, 0, :tuple, [@list, @list]}, %{}},
    {Enum, :sum, 1} => {[@integers], @integer, %{}},
    {Enum, :take, 2} => {[@list, @integer], @list, %{}},
    {Enum, :with_index, 2} =>
      {[@list, @integer], {:type, 0, :list, [{:type, 0, :tuple, [@any, @integer]}]}, %{}},
    {Enum, :zip, 2} =>
      {[@list, @list], {:type, 0, :list, [{:type, 0, :tuple, [@any, @any]}]}, %{}},
    {Float, :to_string, 1} => {[@float], @binary, %{}},
    {Path, :basename, 1} => {[@binary], @binary, %{}},
    {Path, :basename, 2} => {[@binary, @binary], @binary, %{}},
    {Path, :dirname, 1} => {[@binary], @binary, %{}},
    {Path, :extname, 1} => {[@binary], @binary, %{}},
    {Path, :join, 2} => {[@binary, @binary], @binary, %{}},
    {Path, :rootname, 1} => {[@binary], @binary, %{}},
    {Path, :rootname, 2} => {[@binary, @binary], @binary, %{}},
    {Path, :split, 1} => {[@binary], @texts, %{}},
    {String, :contains?, 2} => {[@binary, @binary], @boolean, %{}},
    {String, :ends_with?, 2} => {[@binary, @binary], @boolean, %{}},
    {String, :replace, 3} => {[@binary, @some_text, @binary], @binary, %{}},
    {String, :replace_leading, 3} => {[@binary, @some_text, @binary], @binary, %{}},
    {String, :replace_prefix, 3} => {[@binary, @binary, @binary], @binary, %{}},
    {String, :replace_suffix, 3} => {[@binary, @binary, @binary], @binary, %{}},
    {String, :replace_trailing, 3} => {[@binary, @some_text, @binary], @binary, %{}},
    {String, :split, 2} => {[@binary, @binary], @texts, %{}},
    {String, :starts_with?, 2} => {[@binary, @binary], @boolean, %{}},
    {String, :trim, 2} => {[@binary, @some_text], @binary, %{}},
    {:erlang, :++, 2} => {[@list, @list], @list, %{}},
    {:erlang, :--, 2} => {[@list, @list], @list, %{}},
    {:erlang, :cancel_timer, 1} =>
      {[@reference], {:type, 0, :union, [@length, {:atom, 0, false}]}, %{}},
    {:erlang, :function_exported, 3} => {[@atom, @atom, {:type, 0, :arity, []}], @boolean, %{}},
    {:erlang, :length, 1} => {[@list], @length, %{}},
    {:erlang, :monotonic_time, 1} => {[@unit], @integer, %{}},
    {:erlang, :send, 2} => {[@pid, @any], @any, %{}},
    {:erlang, :system_time, 1} => {[@unit], @integer, %{}},
    {:lists, :delete, 2} => {[@any, @list], @list, %{}},
    {:lists, :member, 2} => {[@any, @list], @boolean, %{}},
    {:lists, :reverse, 2} => {[@list, @list], @list, %{}},
    # By its `@spec` this one also takes an iterator, and there are values of that type for which it raises.
    {:maps, :to_list, 1} => {[{:type, 0, :map, []}], @list, %{}},
    {:math, :atan, 1} => {[@float], @float, %{}},
    {:math, :atan2, 2} => {[@float, @float], @float, %{}},
    {:math, :ceil, 1} => {[@float], @float, %{}},
    {:math, :cos, 1} => {[@float], @float, %{}},
    {:math, :floor, 1} => {[@float], @float, %{}},
    {:math, :sin, 1} => {[@float], @float, %{}},
    {:math, :tanh, 1} => {[@float], @float, %{}}
  }

  @doc """
  Does this library function return for all arguments that fit its own `@spec`?

  A form with default arguments has no `@spec`. It is read as a call of the long form, so only that one is listed.

      iex> Sequent.Returning.always?({String, :length, 1})
      true
      iex> Sequent.Returning.always?({String, :to_integer, 1})
      false
  """
  @spec always?(mfa()) :: boolean()
  def always?({module, name, arity}) do
    case @specs do
      %{^module => functions} -> {name, arity} in functions
      _ -> false
    end
  end

  @doc "All functions for which `always?/1` is true, for tests."
  @spec all() :: [mfa()]
  def all,
    do: for({module, functions} <- @specs, {name, arity} <- functions, do: {module, name, arity})

  @doc """
  A `@spec` that holds for a library function in addition to its own, or `nil`. For arguments that fit, the function also
  returns.
  """
  @spec signature(mfa()) :: Sequent.Reader.signature() | nil
  def signature(function), do: @signatures[function]

  @doc "All functions that have such a `@spec`, for tests."
  @spec signatures() :: %{mfa() => Sequent.Reader.signature()}
  def signatures, do: @signatures
end
