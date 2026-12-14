# frozen_string_literal: true

module Api
  module V1
    # POST /api/v1/song_matches { tracks: [{ artist:, title:, album: }, …] }: the Spotify song for each,
    # or null. The app asks when a moment from Apple's Journaling Suggestions has songs in it:
    # Apple gives only the artist and title, and a song goes into the entry as a Spotify link,
    # which makes it one of the entry's songs (SpotifyCatalog).
    class SongMatchesController < BaseController
      MAX = 8

      def create
        tracks = Array(params[:tracks]).first(MAX).map do |track|
          track = track.respond_to?(:permit) ? track.permit(:artist, :title, :album) : {}
          SpotifyCatalog.find(artist: track[:artist].to_s.first(200), title: track[:title].to_s.first(200),
                              album: track[:album].to_s.first(200))
        end
        render json: { matches: tracks.map { |match| match&.as_json } }
      end
    end
  end
end
