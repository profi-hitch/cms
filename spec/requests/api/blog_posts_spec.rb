# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Blog API (api/cms/v1)', type: :request do
  init_site

  let(:current_site) { Cama::Site.first.decorate }
  let(:post_type) { current_site.post_types.find_by(slug: 'post') }
  let(:category) { post_type.categories.create!(name: 'Careers', slug: 'careers') }

  before do
    allow_any_instance_of(Api::Cms::V1::BaseController).to receive(:current_site).and_return(current_site)
  end

  def make_post(slug, published_at:, created_at: 3.days.ago)
    post = create(:post, site: current_site, post_type: post_type, slug: slug, title: slug.titleize,
                         published_at: published_at)
    post.update_columns(created_at: created_at)
    post.assign_category(category.id)
    post
  end

  def listed_slugs(params = {})
    get '/api/cms/v1/post_types/post', params: params
    JSON.parse(response.body).dig('data', 'relationships', 'posts', 'data').map { |p| p['slug'] }
  end

  describe 'scheduled posts' do
    before { make_post('live-post', published_at: 1.day.ago) }

    let!(:scheduled) { make_post('scheduled-post', published_at: 2.days.from_now) }

    it 'leaves a future-dated post out of the main list' do
      expect(listed_slugs).to include('live-post')
      expect(listed_slugs).not_to include('scheduled-post')
    end

    it 'leaves a future-dated post out of category lists' do
      slugs = listed_slugs(category_slug: 'careers')
      expect(slugs).to include('live-post')
      expect(slugs).not_to include('scheduled-post')
    end

    it 'returns 404 for a future-dated post opened directly' do
      get '/api/cms/v1/posts/scheduled-post'
      expect(response).to have_http_status(:not_found)
    end

    it 'shows the post once its date has passed' do
      scheduled.update_columns(published_at: 1.minute.ago)
      expect(listed_slugs).to include('scheduled-post')
      get '/api/cms/v1/posts/scheduled-post'
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'ordering and dates' do
    it 'sorts by publish date, not by last edit' do
      older = make_post('older-post', published_at: 5.days.ago)
      make_post('newer-post', published_at: 1.day.ago)
      older.update_columns(updated_at: Time.current)

      slugs = listed_slugs
      expect(slugs.index('newer-post')).to be < slugs.index('older-post')
    end

    it 'falls back to created_at when no publish date is set' do
      make_post('undated-post', published_at: nil, created_at: 10.days.ago)
      get '/api/cms/v1/posts/undated-post'
      attrs = JSON.parse(response.body).dig('data', 'attributes')
      expect(Time.zone.parse(attrs['date_published'])).to be_within(1.second).of(10.days.ago)
    end

    it 'returns category slugs, the publish date and empty blog fields on a post' do
      make_post('plain-post', published_at: 2.days.ago)
      get '/api/cms/v1/posts/plain-post'
      body = JSON.parse(response.body)
      attrs = body.dig('data', 'attributes')

      expect(body.dig('data', 'relationships', 'categories').map { |c| c['slug'] }).to include('careers')
      expect(attrs).to include('published_at', 'date_published', 'hero_alt', 'author_slug')
      expect(attrs['key_takeaways']).to eq([])
      expect(attrs['faq']).to eq([])
    end
  end

  describe 'blog custom fields' do
    before do
      extras = post_type.add_custom_field_group({ name: 'Blog SEO extras', slug: 'blog-seo-extras' })
      extras.add_manual_field({ name: 'Hero alt', slug: 'hero_alt' }, { field_key: 'text_box' })
      extras.add_manual_field({ name: 'Key takeaways', slug: 'key_takeaways' }, { field_key: 'text_area' })
      extras.add_manual_field({ name: 'Author', slug: 'author_slug' }, { field_key: 'text_box' })
      faq = post_type.add_custom_field_group({ name: 'FAQ', slug: 'blog-faq', is_repeat: true })
      faq.add_manual_field({ name: 'Question', slug: 'faq_question' }, { field_key: 'text_box' })
      faq.add_manual_field({ name: 'Answer', slug: 'faq_answer' }, { field_key: 'text_area' })
    end

    it 'returns hero alt, takeaways, author and FAQ pairs' do
      post = make_post('rich-post', published_at: 1.day.ago)
      post.set_field_value('hero_alt', 'Nurse reviewing a schedule ')
      post.set_field_value('key_takeaways', "First point\r\n\r\nSecond point\n")
      post.set_field_value('author_slug', 'anthony-romano')
      post.set_field_value('faq_question', 'Is it free?', group_number: 0)
      post.set_field_value('faq_answer', 'Yes, for job seekers.', group_number: 0)
      post.set_field_value('faq_question', 'Who sees my name?', group_number: 1)
      post.set_field_value('faq_answer', 'Only employers you say yes to.', group_number: 1)
      post.set_field_value('faq_question', 'Unanswered?', group_number: 2)

      get '/api/cms/v1/posts/rich-post'
      attrs = JSON.parse(response.body).dig('data', 'attributes')

      expect(attrs['hero_alt']).to eq('Nurse reviewing a schedule')
      expect(attrs['key_takeaways']).to eq(['First point', 'Second point'])
      expect(attrs['author_slug']).to eq('anthony-romano')

      get '/api/cms/v1/post_types/post'
      listed = JSON.parse(response.body).dig('data', 'relationships', 'posts', 'data')
      expect(listed.find { |p| p['slug'] == 'rich-post' }['author_slug']).to eq('anthony-romano')
      expect(attrs['faq']).to eq([
                                   { 'question' => 'Is it free?', 'answer' => 'Yes, for job seekers.' },
                                   { 'question' => 'Who sees my name?', 'answer' => 'Only employers you say yes to.' }
                                 ])
    end
  end
end
