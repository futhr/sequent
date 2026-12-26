defmodule Sequent.Test.Samples do
  @moduledoc "Small functions that the tests read. Several are impure in a way that is easy to miss."

  @spec double(integer()) :: integer()
  def double(n), do: n * 2

  def even?(0), do: true
  def even?(n), do: odd?(n - 1)
  def odd?(0), do: false
  def odd?(n), do: even?(n - 1)

  def shout(words), do: Enum.map(words, &String.upcase/1)
  def newest(dates), do: Enum.max(dates, Date)

  def tell(pid, words), do: Enum.each(words, &send(pid, &1))
  def each(list, fun), do: Enum.each(list, fun)
  def call(fun), do: fun.()
  def module_call(module), do: module.run()
  def field(map), do: map.name
  def now, do: DateTime.utc_now()
  def zone(date), do: DateTime.shift_zone!(date, "Europe/Oslo")
  def setting, do: Application.get_env(:sequent, :nothing)
  def wait, do: receive(do: (message -> message))
  def known_atom(text), do: String.to_existing_atom(text)
  def cycle_a(n) when n > 0, do: cycle_b(n - 1)
  def cycle_a(_), do: 0
  def cycle_b(n), do: if(n == 7, do: self(), else: cycle_a(n))
  def picked(list), do: Enum.random(list)
  def by_module(list, module), do: Enum.sort(list, module)
end
