defmodule Sequent.Library do
  @moduledoc """
  What is known about code that Sequent does not read: which functions of the VM and of the standard library are
  pure.

  Pure means: the result depends on the arguments alone, and nothing else is touched. Each list here names what is
  **allowed**. A function that is on no list counts as one with effects. That costs proofs when a list is too
  short, but it cannot make a false one.

  These lists are part of what a proof relies on. A test derives the exceptions again from the compiled
  standard library, and fails when they differ from the ones written here.
  """

  # Functions of the module `:erlang` that depend on nothing but their arguments.
  @erlang ~w[
    * + ++ - -- / /= < =/= =:= =< == > >= abs adler32 and append_element atom_to_binary atom_to_list band
    binary_part binary_to_atom binary_to_float binary_to_integer binary_to_list bit_size bitstring_to_list
    bnot bor bsl bsr bxor byte_size ceil convert_time_unit crc32 crc32_combine adler32_combine delete_element
    div element float float_to_binary float_to_list floor fun_info hd insert_element integer_to_binary
    integer_to_list iolist_size iolist_to_binary iolist_to_iovec is_atom is_binary is_bitstring is_boolean
    is_float is_function is_integer is_list is_map is_map_key is_number is_pid is_port is_record is_reference
    is_tuple length list_to_atom list_to_binary list_to_bitstring list_to_float list_to_integer list_to_tuple
    make_fun make_tuple map_get map_size max md5 min not or phash2 rem round setelement split_binary
    term_to_binary term_to_iovec tl trunc tuple_size tuple_to_list xor andalso orelse
  ]a

  # These end the calculation. They have no effect on anything else.
  @raising [error: 1, error: 2, error: 3, raise: 3, throw: 1, exit: 1, nif_error: 1, nif_error: 2]

  # Erlang modules in which every function is pure.
  @erlang_modules [
    :array,
    :base64,
    :binary,
    :dict,
    :gb_sets,
    :gb_trees,
    :lists,
    :maps,
    :math,
    :orddict,
    :ordsets,
    :proplists,
    :queue,
    :re,
    :sets,
    :string,
    :unicode,
    :unicode_util,
    :uri_string
  ]

  @single [
    {:crypto, :hash, 2},
    {:crypto, :hash_equals, 2},
    {:crypto, :mac, 3},
    {:crypto, :mac, 4},
    {:crypto, :exor, 2},
    {:io_lib, :format, 2},
    {:io_lib, :printable_list, 1},
    {:calendar, :date_to_gregorian_days, 1},
    {:calendar, :date_to_gregorian_days, 3},
    {:calendar, :day_of_the_week, 1},
    {:calendar, :day_of_the_week, 3},
    {:calendar, :gregorian_days_to_date, 1},
    {:calendar, :is_leap_year, 1},
    {:calendar, :last_day_of_the_month, 2},
    {Kernel, :inspect, 1},
    {Kernel, :inspect, 2}
  ]

  # Modules of Elixir's standard library in which every function is pure, except for those named. An exception
  # reads the clock, a random source, the configuration, the file system or the table of atoms.
  @elixir_modules %{
    Access => [],
    Atom => [],
    Base => [],
    Bitwise => [],
    Calendar => [
      get_time_zone_database: 0,
      put_time_zone_database: 1,
      strftime: 2,
      strftime: 3
    ],
    Calendar.ISO => [],
    Date => [utc_today: 0, utc_today: 1],
    Date.Range => [],
    DateTime => [
      add: 2,
      add: 3,
      from_naive: 2,
      from_naive!: 2,
      new: 2,
      new: 3,
      new!: 2,
      new!: 3,
      now: 1,
      now: 2,
      now!: 1,
      now!: 2,
      shift: 2,
      shift_zone: 2,
      shift_zone!: 2,
      utc_now: 0,
      utc_now: 1,
      utc_now: 2
    ],
    Duration => [],
    Enum => [random: 1, shuffle: 1, take_random: 2],
    Float => [],
    Function => [],
    Integer => [],
    Keyword => [],
    List => [to_existing_atom: 1],
    List.Chars => [],
    Map => [],
    MapSet => [],
    NaiveDateTime => [local_now: 0, local_now: 1, utc_now: 0, utc_now: 1, utc_now: 2],
    Path => [
      absname: 1,
      absname: 2,
      expand: 1,
      expand: 2,
      relative_to_cwd: 1,
      relative_to_cwd: 2,
      safe_relative: 1,
      safe_relative: 2,
      safe_relative_to: 2,
      wildcard: 1,
      wildcard: 2
    ],
    Range => [],
    Regex => [],
    String => [to_existing_atom: 1],
    String.Chars => [],
    Time => [utc_now: 0, utc_now: 1, utc_now: 2],
    Tuple => [],
    URI => [default_port: 2],
    Version => []
  }

  # Modules whose own `@spec`s are believed about the results of their functions. `Date`, `Time`, `DateTime`,
  # `NaiveDateTime`, `Duration` and `Calendar.ISO` are missing on purpose: some of their functions return
  # values that their `@spec` excludes, such as a negative microsecond.
  @trusted_specs [
    Atom,
    Base,
    Enum,
    Integer,
    Keyword,
    List,
    Map,
    MapSet,
    String,
    String.Chars,
    Tuple,
    URI,
    Version,
    :binary,
    :lists,
    :maps,
    :math
  ]
  # The second argument of `:lists.reverse/2` can be anything, and then the result is not a proper list.
  @wrong_specs [{:lists, :reverse, 2}, {:binary, :compile_pattern, 1}]

  @doc """
  How a function counts when its code is not looked at.

    * `:pure` - on one of the lists;
    * `:effect` - known to be an exception on them;
    * `:unlisted` - on no list, so its code has to be read to find out.

      iex> Sequent.Library.purity({Enum, :map, 2})
      :pure
      iex> Sequent.Library.purity({Enum, :random, 1})
      :effect
      iex> Sequent.Library.purity({:erlang, :self, 0})
      :unlisted
  """
  @spec purity(mfa()) :: :pure | :effect | :unlisted
  def purity({:erlang, name, arity}) do
    if name in @erlang or {name, arity} in @raising, do: :pure, else: :unlisted
  end

  def purity({module, _, _}) when module in @erlang_modules, do: :pure
  def purity(function) when function in @single, do: :pure

  def purity({module, name, arity}) do
    case @elixir_modules do
      %{^module => exceptions} -> if {name, arity} in exceptions, do: :effect, else: :pure
      _ -> :unlisted
    end
  end

  @doc "The modules of Elixir's standard library that are listed as pure, with their exceptions."
  @spec elixir_modules() :: %{module() => [{atom(), arity()}]}
  def elixir_modules, do: @elixir_modules

  @doc "Is this a module of the standard library that is listed as pure?"
  @spec standard?(module()) :: boolean()
  def standard?(module), do: is_map_key(@elixir_modules, module) or module in @erlang_modules

  @doc "The modules whose `@spec`s are believed about results. A test runs their functions and compares."
  @spec trusted_specs() :: [module()]
  def trusted_specs, do: @trusted_specs

  @doc """
  Is the `@spec` of this function believed about its result?

      iex> Sequent.Library.trusted_spec?({String, :length, 1})
      true
      iex> Sequent.Library.trusted_spec?({Duration, :negate, 1})
      false
  """
  @spec trusted_spec?(mfa()) :: boolean()
  def trusted_spec?({module, _, _} = function),
    do: module in @trusted_specs and function not in @wrong_specs
end
