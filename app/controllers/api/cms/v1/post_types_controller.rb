module Api
  module Cms
    module V1
      class PostTypesController < BaseController
        include Rails.application.routes.url_helpers

        def index
          @post_types = current_site.post_types
          render json: @post_types.map { |post_type| post_type.decorate.as_json }
        end

        def show
          begin
            @post_type = current_site.post_types.find_by(slug: params[:slug]).decorate
          rescue StandardError
            return render json: { errors: [{ title: 'Post Type Not Found', detail: 'The specified post type could not be found.' }] }, status: :not_found
          end
        
          # Apply free-text search if the `query` parameter is present
          search_query = params[:query].to_s.strip
          posts = @post_type.the_posts.distinct
          categories = @post_type.categories.no_empty
          post_tags = @post_type.post_tags
        
          if params[:category_slug].present?
            category = categories.find_by(slug: params[:category_slug])
            # Narrow the already-filtered list instead of replacing it with category.posts,
            # which skipped the front visibility and scheduled-date filters.
            posts = posts.where(id: category.posts.reorder(nil).select(:id)) if category.present?
          end
        
          if search_query.present?
            # Search in posts, categories, and post tags
            post_query = posts.where("title ILIKE :query OR content ILIKE :query", query: "%#{search_query}%")
            categories = categories.where("name ILIKE :query", query: "%#{search_query}%")
            post_tags = post_tags.where("name ILIKE :query", query: "%#{search_query}%")
        
            # Combine all post IDs and fetch unique posts
            all_post_ids = (
              post_query.reorder(nil).pluck(:id) +
              categories.flat_map { |category| category.posts.reorder(nil).pluck(:id) } +
              post_tags.flat_map { |post_tag| post_tag.posts.reorder(nil).pluck(:id) }
            ).uniq
            posts = posts.where(id: all_post_ids)
          end
        
          # Newest first by publish date (scheduled date, else created date). Sorting by
          # updated_at moved an old post to the top every time it was edited.
          table = CamaleonCms::Post.table_name
          visible_ids = live_posts(posts.published).reorder(nil).select(:id)
          posts = CamaleonCms::Post.where(id: visible_ids)
                                   .reorder(Arel.sql("COALESCE(#{table}.published_at, #{table}.created_at) DESC, #{table}.id DESC"))
                                   .paginate(page: params[:page], per_page: params[:per_page] || current_site.front_per_page)
                                   .preload(:metas)
          categories = categories.eager_load(:metas).decorate
          post_tags = post_tags.eager_load(:metas)
        
          response_data = {
            data: {
              id: @post_type.id,
              type: 'post_type',
              attributes: {
                slug: @post_type.slug,
                name: @post_type.name,
                description: @post_type.description,
                created_at: @post_type.created_at,
                updated_at: @post_type.updated_at
              },
              relationships: {
                posts: {
                  data: posts.map do |post|
                    seo_meta = post.get_meta('_default') || {}
                    seo_data = seo_meta.is_a?(String) ? JSON.parse(seo_meta) : seo_meta
        
                    post.as_json.merge(
                      date_published: date_published(post),
                      author_slug: field_value(post, 'author_slug'),
                      image: post.get_meta('thumb'),
                      categories: post.categories.map { |category| { id: category.id, name: category.name, slug: category.slug } },
                      meta: {
                        seo_title: seo_data['seo_title'],
                        seo_description: seo_data['seo_description'],
                        seo_author: seo_data['seo_author'],
                        seo_image: seo_data['seo_image'],
                        seo_canonical: seo_data['seo_canonical']
                      }
                    )
                  end
                },
                categories: {
                  data: categories.as_json
                },
                post_tags: {
                  data: post_tags.as_json
                }
              }
            },
            meta: {
              total_posts: posts.total_entries,
              total_pages: posts.total_pages,
              current_page: posts.current_page,
              per_page: params[:per_page] || current_site.front_per_page
            }
          }
        
          render json: response_data, status: :ok
        end  
      end  
    end
  end
end
