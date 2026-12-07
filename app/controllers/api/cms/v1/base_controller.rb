module Api
  module Cms
    module V1
      class BaseController < CamaleonCms::CamaleonController
        before_action :set_default_format
        skip_before_action :verify_authenticity_token
        include CamaleonCms::FrontendConcern
        include CamaleonCms::Frontend::ApplicationHelper

        private

        def set_default_format
          request.format = :json
        end

        def render_error(message, status = :unprocessable_entity)
          render json: { error: message }, status: status
        end

        # Scheduled publishing. A post whose "Published Date" (Visibility Posts plugin)
        # is still in the future stays out of the public API until that moment, even if
        # its status is already "published". Applied here directly so it does not depend
        # on the plugin's filter hook running on every code path (category lists skipped it).
        def live_posts(scope)
          table = CamaleonCms::Post.table_name
          scope.where("#{table}.published_at IS NULL OR #{table}.published_at <= ?", Time.current)
        end

        # The date readers and search engines should see as the publish date:
        # the scheduled/published date when set, otherwise when the post was created.
        def date_published(post)
          post.published_at.presence || post.created_at
        end

        # Optional blog custom fields (Admin > Settings > Custom Fields, attached to the
        # "Post" content type). All are optional; missing fields come back as nil or [].
        #   hero_alt       text      alt text for the hero image
        #   key_takeaways  textarea  one takeaway per line
        #   author_slug    text      author key used by the website (e.g. anthony-romano)
        #   faq_question   text      repeatable group, paired with faq_answer
        #   faq_answer     textarea
        def blog_fields(post)
          {
            hero_alt: field_value(post, 'hero_alt'),
            key_takeaways: field_value(post, 'key_takeaways').to_s.split(/\r?\n/).map(&:strip).reject(&:empty?),
            author_slug: field_value(post, 'author_slug'),
            faq: faq_items(post)
          }
        end

        def field_value(post, key)
          value = post.get_field_value(key)
          value.is_a?(String) ? value.strip.presence : value.presence
        rescue StandardError
          nil
        end

        # Works whether the FAQ fields are set up as a repeatable group (one group per
        # question) or as "multiple" fields inside a single group.
        def faq_items(post)
          groups = post.get_fields_grouped(%w[faq_question faq_answer])
          items = groups.flat_map do |group|
            questions = Array(group['faq_question'])
            answers = Array(group['faq_answer'])
            questions.each_with_index.map do |question, i|
              { question: question.to_s.strip, answer: answers[i].to_s.strip }
            end
          end
          items.reject { |item| item[:question].empty? || item[:answer].empty? }
        rescue StandardError
          []
        end
      end
    end
  end
end
