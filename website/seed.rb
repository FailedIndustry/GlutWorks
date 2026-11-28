# Run inside the pinned Discourse container with Rails runner.
require "uri"

root = File.dirname(__FILE__)
system_user = Discourse.system_user
SiteSetting.title = "GlutWorks"
SiteSetting.site_description = "A Half-Life 2 roleplay community for Garry’s Mod"
SiteSetting.default_homepage = "categories"
if ENV["FORUM_MODE"] == "local"
  require_relative "local-storage"
  email = ENV.fetch("DISCOURSE_DEVELOPER_EMAILS")
  unless User.real.where(admin: true).exists?
    Rails.application.load_tasks
    Rake::Task["admin:invite"].invoke(email)
    User.find_by_email(email).grant_moderation!
  end
end

categories = [
  ["Start Here", "start-here", "546E70", true],
  ["Handbook", "player-handbook", "667753", true],
  ["Announcements", "announcements", "99562C", true],
  ["Player Help", "player-help", "466E85", false],
  ["Community & Events", "community-events", "817042", false],
  ["City Bulletin", "city-bulletin", "765E70", false],
]
Category.transaction do
  categories.each_with_index do |(name, slug, color, staff_only), position|
    category = Category.find_or_initialize_by(slug: slug)
    category.assign_attributes(name: name, color: color, user: system_user, position: position)
    category.set_permissions(everyone: staff_only ? :readonly : :full, staff: :full)
    category.save!
  end
end

# These are native group messages. Discourse lets new users message a group
# marked messageable by everyone without opening unsolicited user-to-user PMs.
Group[:moderators].update!(messageable_level: Group::ALIAS_LEVELS.fetch(:everyone))
def compose(title, body)
  query = URI.encode_www_form(groupname: "moderators", title: title, body: body)
  "/new-message?#{query}"
end
report = compose("Player report", "Time and time zone:\nCharacter(s) involved:\nWhat happened:\n")
appeal = compose("Appeal a decision", "Decision and date:\nCharacter or account involved:\nReason for review:\n")
contact = <<~MD
  [File a private report](#{report}) · [Appeal a decision](#{appeal})

  Sign in or create a forum account to send your message to the moderation team. You can do this while banned from the game. Include the time, your character name and what you would like reviewed. Staff will reply in the same conversation.

  Attach relevant screenshots to the private message. For an appeal, ask for review by a moderator outside the original decision.
MD
items = JSON.parse(File.read(File.join(root, "../addons.json"))).select { |item| item.fetch("required") }
workshop = "Subscribe to these addons in Steam before joining GlutWorks.\n\n" +
  items.map { |item| "- [#{item.fetch('title').gsub(/[\[\]]/) { |c| "\\#{c}" }}](https://steamcommunity.com/sharedfiles/filedetails/?id=#{Integer(item.fetch('id'))})" }.join("\n")

address = ENV["GAME_ADDRESS"].presence
raise "Invalid GAME_ADDRESS" if address && !address.match?(/\A[a-zA-Z0-9.-]+(:\d{1,5})?\z/)
connect = address ? "Open the Garry’s Mod console and enter `connect #{address}`." : "The public server address will appear here when the server opens."
pages = [
  ["play", "Play GlutWorks", "start-here", File.read("#{root}/content/start.md").sub("{{connect}}", connect)],
  ["handbook", "Player handbook", "player-handbook", File.read("#{root}/content/handbook.md")],
  ["workshop", "Required Steam Workshop addons", "start-here", workshop],
  ["contact-staff", "Contact staff", "start-here", contact],
]
pages.each do |path, title, slug, raw|
  Topic.transaction do
    link = Permalink.find_or_initialize_by(url: path)
    if link.new_record?
      post = PostCreator.create!(system_user, title: title, raw: raw, skip_validations: true,
                                 category: Category.find_by!(slug: slug).id)
      link.update!(topic: post.topic)
      post.topic.update_pinned(true, path == "play")
    elsif link.topic&.first_post&.raw != raw
      link.topic.first_post.revise(system_user, { raw: raw }, skip_validations: true)
    end
  end
end

theme = Theme.find_or_initialize_by(name: "GlutWorks", user_id: system_user.id)
nav = '<nav class="gw-links" aria-label="GlutWorks"><div class="wrap">' +
  pages.map { |path, title, _, _| %(<a href="/#{path}">#{title}</a>) }.join +
  '</div></nav>'
theme.set_field(target: :common, name: :after_header, value: nav)
theme.set_field(target: :common, name: :scss, value: File.read("#{root}/theme.scss"))
theme.save!
theme.set_default! unless theme.default?
puts "GlutWorks forum seeded with #{pages.size} pages and #{items.size} required addons."
