# frozen_string_literal: true

# Runs EncryptionKeySwap over every encrypted table, one small batch per job, so a deploy or a restart
# picks up where it was and other jobs get their turn. Started by `rake encryption:reencrypt`.
class EncryptionKeySwapWorker
  include Sidekiq::Job

  sidekiq_options retry: 10, queue: :default

  def perform(model_name = nil, after = 0)
    models = EncryptionKeySwap.models
    index = model_name ? models.index { |model| model.name == model_name } : 0
    raise ArgumentError, "No encrypted model #{model_name}" unless index

    last_id = EncryptionKeySwap.reencrypt_batch(models[index], after: after)
    if last_id
      self.class.perform_async(models[index].name, last_id)
    elsif models[index + 1]
      self.class.perform_async(models[index + 1].name, 0)
    else
      logger.info("Encryption key swap: reached the end. Check it with `rake encryption:status`.")
    end
  end
end
