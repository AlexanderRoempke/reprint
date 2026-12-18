defmodule Reprint.ContractsTest do
  use ExUnit.Case, async: true

  test "bounded numeric input excludes booleans, empty, text and oversized lists" do
    assert Reprint.Platform.valid_values?([1, 2.5, -4])

    for input <- [[], [true], ["1"], nil, Enum.to_list(1..1001)] do
      refute Reprint.Platform.valid_values?(input)
    end
  end
end
