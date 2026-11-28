# Exercise the normal Discourse post/upload services, with disposable database rows.
require "net/http"
raise "This check is only for the local forum" unless SiteSetting.s3_endpoint == "http://127.0.0.1:4090"
ActiveRecord::Base.transaction do
  members = %w[sender outsider].map do |role|
    name = "gw_#{role}_#{SecureRandom.hex(3)}"
    User.create!(username: name, email: "#{name}@localhost.test", password: SecureRandom.hex(20),
                 active: true, approved: true, trust_level: 0)
  end
  sender, outsider = members
  moderators = Group[:moderators]
  reviewer = moderators.users.real.first!
  raise "new member cannot contact staff" unless sender.guardian.can_send_private_message?(moderators)
  raise "handbook writable by new member" if sender.guardian.can_create_topic_on_category?(Category.find_by!(slug: "player-handbook"))
  raise "help board inaccessible" unless sender.guardian.can_create_topic_on_category?(Category.find_by!(slug: "player-help"))

  Tempfile.create(["glutworks-evidence", ".png"]) do |file|
    system("magick", "-size", "32x32", "xc:##{SecureRandom.hex(3)}", file.path, exception: true)
    upload = UploadCreator.new(file, "screenshot.png", for_private_message: true).create_for(sender.id)
    raise upload.errors.full_messages.join(", ") unless upload.persisted?
    begin
      post = PostCreator.create!(sender, title: "Private report from a new player", archetype: Archetype.private_message,
                                 target_group_names: moderators.name, raw: "Please review the attached screenshot.\n\n![Evidence](#{upload.short_url})",
                                 skip_jobs: true)
      upload.reload
      raise "evidence missing from private message" unless upload.secure? && upload.access_control_post_id == post.id
      [sender, reviewer].each do |user|
        raise "participant denied" unless user.guardian.can_see_topic?(post.topic) && user.guardian.can_see_upload?(upload)
      end
      [outsider.guardian, Guardian.new].each do |guardian|
        raise "unrelated user can read case" if guardian.can_see_topic?(post.topic) || guardian.can_see_upload?(upload)
      end
      signed = URI(Discourse.store.url_for(upload))
      raise "evidence download failed" unless Net::HTTP.get_response(signed).code == "200"
      if ENV["FORUM_ORIGIN"].present?
        remote = URI("http://127.0.0.1") # exercise the download proxy from inside its container
        remote.path, remote.query = signed.path, signed.query
        raise "tailnet evidence download failed" unless Net::HTTP.get_response(remote).code == "200"
        remote.query = nil
        raise "unsigned tailnet evidence is public" unless Net::HTTP.get_response(remote).code == "403"
      end
      signed.query = nil
      raise "unsigned evidence is public" unless Net::HTTP.get_response(signed).code == "403"
    ensure
      Discourse.store.delete_file(URI(upload.url).path.delete_prefix("/"))
    end
  end
  raise ActiveRecord::Rollback
end
puts "Forum permissions, private reports and signed attachment downloads passed."
