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

  # The process dictionary. A process that is started for one call takes it along when it ends.
  @own_process [
    {Process, :get, 0},
    {Process, :get, 1},
    {Process, :get, 2},
    {Process, :get_keys, 0},
    {Process, :get_keys, 1},
    {Process, :put, 2},
    {Process, :delete, 1},
    {:erlang, :get, 0},
    {:erlang, :get, 1},
    {:erlang, :get_keys, 0},
    {:erlang, :get_keys, 1},
    {:erlang, :put, 2},
    {:erlang, :erase, 0},
    {:erlang, :erase, 1}
  ]

  @makes_function [
    {:erlang, :make_fun, 3},
    {Function, :capture, 3},
    {:erlang, :binary_to_term, 1},
    {:erlang, :binary_to_term, 2}
  ]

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
    {:io_lib_format, :fwrite_g, 1},
    {:erlang, :decode_packet, 3},
    {:calendar, :datetime_to_gregorian_seconds, 1},
    {:calendar, :gregorian_seconds_to_datetime, 1},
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

  # These touch nothing either, but what they return is new each time. Since Erlang/OTP 28 an expression is compiled to a reference, so
  # `Regex.compile("a") == Regex.compile("a")` is false. An older version may run the code as well, and there it is true.
  @new_each_time [
    {Regex, :compile, 1},
    {Regex, :compile, 2},
    {Regex, :compile!, 1},
    {Regex, :compile!, 2},
    {Regex, :recompile, 1},
    {Regex, :recompile!, 1},
    {String, :splitter, 2},
    {String, :splitter, 3},
    {:binary, :compile_pattern, 1},
    {:re, :compile, 1},
    {:re, :compile, 2},
    {:re, :import, 1}
  ]

  # What these return depends on what an expression or a compiled pattern matches, and not on which one it is.
  @only_match [
    {Kernel, :=~, 2},
    {Regex, :match?, 2},
    {Regex, :named_captures, 2},
    {Regex, :named_captures, 3},
    {Regex, :names, 1},
    {Regex, :opts, 1},
    {Regex, :replace, 3},
    {Regex, :replace, 4},
    {Regex, :run, 2},
    {Regex, :run, 3},
    {Regex, :scan, 2},
    {Regex, :scan, 3},
    {Regex, :source, 1},
    {Regex, :split, 2},
    {Regex, :split, 3},
    {String, :contains?, 2},
    {String, :match?, 2},
    {String, :replace, 3},
    {String, :replace, 4},
    {String, :split, 2},
    {String, :split, 3},
    {:binary, :match, 2},
    {:binary, :match, 3},
    {:binary, :matches, 2},
    {:binary, :matches, 3},
    {:binary, :replace, 3},
    {:binary, :replace, 4},
    {:binary, :split, 2},
    {:binary, :split, 3},
    {:re, :replace, 3},
    {:re, :replace, 4},
    {:re, :run, 2},
    {:re, :run, 3},
    {:re, :split, 2},
    {:re, :split, 3}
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
    Regex,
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
  # The second argument of `:lists.reverse/2` can be anything, and then the result is not a proper list. Before Elixir 1.20,
  # `Integer.extended_gcd(-10, 0)` returns -10, although the `@spec` promises a number that is not negative.
  # `List.myers_difference/3` returns pairs with a `:diff` that is no list. Before Elixir 1.19, `Regex.opts/1` promises a list, while
  # `t:Regex.t/0` allows a binary there.
  @wrong_specs [
    {:lists, :reverse, 2},
    {:binary, :compile_pattern, 1},
    {Integer, :extended_gcd, 2},
    {List, :myers_difference, 3},
    {Regex, :opts, 1}
  ]
  # Right, unless the argument at this position has this value: `String.replace("", "", <<255>>, [])` gives an error.
  @except %{{String, :replace, 4} => {1, ""}}
  # Functions of `Enum` that can give back the end of a list without having looked at it. For all others, a list that does not end
  # in `[]` is an error.
  @parts_of_lists [
    concat: 1,
    concat: 2,
    drop: 2,
    drop_every: 2,
    drop_while: 2,
    map_every: 3,
    reverse: 2,
    slice: 2,
    slide: 3,
    split: 2,
    split_while: 2,
    take_every: 2,
    to_list: 1
  ]

  @doc """
  How a function counts when its code is not looked at.

    * `:pure` - on one of the lists;
    * `:new` - it touches nothing, but two calls with the same arguments can return different things;
    * `:effect` - known to be an exception on them;
    * `:unlisted` - on no list, so its code has to be read to find out.

      iex> Sequent.Library.purity({Enum, :map, 2})
      :pure
      iex> Sequent.Library.purity({Regex, :compile, 1})
      :new
      iex> Sequent.Library.purity({Enum, :random, 1})
      :effect
      iex> Sequent.Library.purity({:erlang, :self, 0})
      :unlisted
  """
  @spec purity(mfa()) :: :pure | :new | :effect | :unlisted
  def purity(function) when function in @new_each_time, do: :new

  def purity({:erlang, name, arity} = function) do
    if function in @single or name in @erlang or {name, arity} in @raising,
      do: :pure,
      else: :unlisted
  end

  def purity({module, _, _}) when module in @erlang_modules, do: :pure
  def purity(function) when function in @single, do: :pure

  def purity({module, name, arity}) do
    case @elixir_modules do
      %{^module => exceptions} -> if {name, arity} in exceptions, do: :effect, else: :pure
      _ -> :unlisted
    end
  end

  @doc """
  Does this function touch nothing but the process that calls it?

      iex> Sequent.Library.own_process?({Process, :put, 2})
      true
      iex> Sequent.Library.own_process?({Process, :register, 2})
      false
  """
  @spec own_process?(mfa()) :: boolean()
  def own_process?(function), do: function in @own_process

  @doc "The functions of the library that return something new each time."
  @spec new_each_time() :: [mfa()]
  def new_each_time, do: @new_each_time

  @doc """
  Does this function look only at what an expression matches, and not at which one it is?

      iex> Sequent.Library.only_matches?({Regex, :run, 2})
      true
      iex> Sequent.Library.only_matches?({Map, :put, 3})
      false
  """
  @spec only_matches?(mfa()) :: boolean()
  def only_matches?(function), do: function in @only_match

  @doc "The functions for which `only_matches?/1` is true."
  @spec only_match() :: [mfa()]
  def only_match, do: @only_match

  @doc "Does this function make a function value out of names? Calling that can do anything."
  @spec makes_function?(mfa()) :: boolean()
  def makes_function?(function), do: function in @makes_function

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
  Does this function of `Enum` go through all of a list, so that it raises for an improper one?

      iex> Sequent.Library.whole_lists?({Enum, :sort, 1})
      true
      iex> Sequent.Library.whole_lists?({Enum, :drop, 2})
      false
  """
  @spec whole_lists?(mfa()) :: boolean()
  def whole_lists?({module, name, arity}),
    do: module == Enum and {name, arity} not in @parts_of_lists

  @doc "The position and the value of an argument with which the function breaks its own `@spec`, or `nil`."
  @spec except(mfa()) :: {non_neg_integer(), term()} | nil
  def except(function), do: @except[function]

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
