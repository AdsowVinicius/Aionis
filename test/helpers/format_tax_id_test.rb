require "test_helper"

class FormatTaxIdTest < ActionView::TestCase
  include ApplicationHelper

  test "pontua CPF e CNPJ, inclusive o CNPJ com letras, e não mexe no resto" do
    assert_equal "529.982.247-25", format_tax_id("52998224725")
    assert_equal "11.222.333/0001-81", format_tax_id("11222333000181")
    assert_equal "12.ABC.345/01DE-35", format_tax_id("12.abc.345/01de-35")
    assert_equal "123", format_tax_id("123")
    assert_nil format_tax_id("")
    assert_nil format_tax_id(nil)
  end
end
