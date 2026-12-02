#!/usr/bin/env ruby
# frozen_string_literal: true

# Rebuild config/credentials.yml.enc to match config/master.key.
# Used during image build after first-boot rotates master.key (MP-9250).

require "active_support"
require "active_support/encrypted_configuration"
require "securerandom"

root = File.expand_path(__dir__)
key_path = File.join(root, "config", "master.key")
cred_path = File.join(root, "config", "credentials.yml.enc")

abort "config/master.key is missing" unless File.file?(key_path)

enc = ActiveSupport::EncryptedConfiguration.new(
  config_path: cred_path,
  key_path: key_path,
  env_key: "RAILS_MASTER_KEY",
  raise_if_missing_key: true
)

decryptable = false
if File.file?(cred_path) && !File.empty?(cred_path)
  begin
    enc.read
    decryptable = true
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    decryptable = false
  end
end

if decryptable
  puts "#{cred_path} matches master.key; left unchanged"
else
  enc.write("secret_key_base: #{SecureRandom.hex(64)}\n")
  puts "Wrote #{cred_path} for current master.key"
end
