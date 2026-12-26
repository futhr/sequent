# One claim for each kind of answer. `test/sequent/answers_test.exs` compares what is printed about them with `shop.txt`.

defmodule Shop.Basket do
  use Sequent

  @spec discount(integer()) :: 0..100
  def discount(percent), do: percent |> max(0) |> min(100)

  @ensures Enum.sum(result) <= limit
  @spec pick([pos_integer()], integer()) :: [pos_integer()]
  def pick([], _), do: []
  def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit)]
  def pick([_ | rest], limit), do: pick(rest, limit)

  @spec first([atom()]) :: atom()
  def first(items), do: hd(items)

  @trusted "Compared with the table of the bank."
  @ensures result >= 0
  @spec rounded(non_neg_integer()) :: non_neg_integer()
  def rounded(cents), do: div(cents + 2, 5) * 5

  @spec steps(pos_integer()) :: :done
  def steps(1), do: :done
  def steps(n) when rem(n, 2) == 0, do: n |> div(2) |> steps()
  def steps(n), do: steps(3 * n + 1)
end

defmodule Shop.Open do
  use Sequent

  @spec spread([integer()]) :: :ok
  def spread(prices) do
    {lowest, highest} = Enum.min_max(prices, fn -> {0, 0} end)
    if lowest <= highest, do: :ok
  end

  @ensures result != 1_000_003 * 1_000_033
  @spec area(pos_integer(), pos_integer()) :: pos_integer()
  def area(width, height) when width > 1 and height > 1, do: width * height
  def area(_, _), do: 1

  @requires amount > 0
  @spec take(integer()) :: integer()
  def take(amount), do: amount - 1

  @spec take_all([integer()]) :: [integer()]
  def take_all(amounts), do: Enum.map(amounts, &take/1)

  @requires amount > 0 and amount < 0
  @ensures result == amount
  @spec impossible(integer()) :: integer()
  def impossible(amount), do: amount

  @requires amount > 0
  @example half(-2)
  @ensures result <= amount
  @spec half(integer()) :: integer()
  def half(amount), do: div(amount, 2)

  @ensures result == :sent
  @spec send_all(integer()) :: :sent
  def send_all(count) when is_atom(count), do: :sent

  law from_the_environment(name :: String.t()), do: System.get_env(name) == System.get_env(name)

  @spec waiting([integer()]) :: :queue.queue(integer())
  def waiting(orders), do: :queue.from_list(orders)

  @spec days(integer()) :: non_neg_integer()
  def days(left) when left > 0, do: 1 + days(left - 1)
  def days(-4_711), do: -1
  def days(_), do: 0

  law days_are_counted(left :: integer()), do: days(left) >= 0
end
