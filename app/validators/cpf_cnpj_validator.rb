class CpfCnpjValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    return if value.blank?

    unless Aionis::TaxId.valid?(value)
      record.errors.add(attribute, options[:message] || I18n.t("errors.messages.cpf_cnpj_invalid"))
    end
  end
end
