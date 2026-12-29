class PasswordsController < Devise::PasswordsController
  layout 'marketing'

  def create
    super
  end

  private

  # A reset can remove the account's passkeys (User#reset_password). Say so, because a phone or
  # laptop goes on offering one that no longer works.
  def set_flash_message!(key, kind, options = {})
    kind = :updated_passkeys_removed if kind == :updated_not_active && resource.passkeys_removed_by_reset.to_i.positive?
    super
  end
end
