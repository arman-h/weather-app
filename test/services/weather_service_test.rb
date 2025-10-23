require 'test_helper'

class WeatherServiceTest < ActiveSupport::TestCase
  setup do
    @service = WeatherService.new
    @valid_zip = '90210'
    @invalid_zip = '00000'
    Rails.cache.clear
  end

  teardown do
    Rails.cache.clear
  end

  test "get_by_zip class method returns weather data" do
    stub_geocoding_api(@valid_zip)
    stub_nws_points_api
    stub_nws_stations_api
    stub_nws_observations_api
    stub_nws_forecast_api

    result = WeatherService.get_by_zip(@valid_zip)

    assert_not_nil result
    assert_equal @valid_zip, result[:zip_code]
    assert_equal 'Beverly Hills, CA', result[:location_name]
  end

  test "caches weather data for 30 minutes" do
    stub_geocoding_api(@valid_zip)
    stub_nws_points_api
    stub_nws_stations_api
    stub_nws_observations_api
    stub_nws_forecast_api

    # First call - should fetch fresh data
    result1 = WeatherService.get_by_zip(@valid_zip)
    assert_equal false, result1[:from_cache], "First call should not be from cache"

    # Verify data is in cache with correct key
    cache_key = "weather_forecast:#{@valid_zip}"
    cached_data = Rails.cache.read(cache_key)
    assert_not_nil cached_data, "Cache should contain data after first call"
    assert_equal @valid_zip, cached_data[:zip_code]

    # Reset WebMock to ensure second call doesn't make new HTTP requests
    WebMock.reset!

    # Re-stub only if cache fails (should not be needed if cache works)
    stub_geocoding_api(@valid_zip)
    stub_nws_points_api
    stub_nws_stations_api
    stub_nws_observations_api
    stub_nws_forecast_api

    result2 = WeatherService.get_by_zip(@valid_zip)
    assert_equal true, result2[:from_cache], "Second call should be from cache"
    assert_equal result1[:zip_code], result2[:zip_code]
    assert_equal result1[:location_name], result2[:location_name]

    result1_without_cache_flag = result1.except(:from_cache)
    result2_without_cache_flag = result2.except(:from_cache)
    assert_equal result1_without_cache_flag, result2_without_cache_flag
  end

  test "cache expires after 30 minutes" do
    stub_geocoding_api(@valid_zip)
    stub_nws_points_api
    stub_nws_stations_api
    stub_nws_observations_api
    stub_nws_forecast_api

    @service.get_by_zip(@valid_zip)

    travel 31.minutes do
      cached = Rails.cache.read("weather_forecast:#{@valid_zip}")
      assert_nil cached
    end
  end

  test "get_coordinates_from_zip returns coordinates and location info" do
    stub_geocoding_api(@valid_zip)

    coords = @service.send(:get_coordinates_from_zip, @valid_zip)

    assert_not_nil coords
    assert_equal 34.0901, coords[:lat]
    assert_equal(-118.4065, coords[:lon])
    assert_equal 'Beverly Hills', coords[:city]
    assert_equal 'CA', coords[:state]
    assert_equal 'Beverly Hills, CA', coords[:location_name]
  end

  test "get_coordinates_from_zip returns nil for invalid zip" do
    stub_request(:get, "https://api.zippopotam.us/us/#{@invalid_zip}")
      .to_return(status: 404, body: '')

    coords = @service.send(:get_coordinates_from_zip, @invalid_zip)

    assert_nil coords
  end

  test "get_coordinates_from_zip handles network errors" do
    stub_request(:get, "https://api.zippopotam.us/us/#{@valid_zip}")
      .to_raise(StandardError.new("Network error"))

    coords = @service.send(:get_coordinates_from_zip, @valid_zip)

    assert_nil coords
  end

  test "format_weather_data returns complete weather hash" do
    coords = { lat: 34.0901, lon: -118.4065, city: 'Beverly Hills', state: 'CA', location_name: 'Beverly Hills, CA' }
    current_weather = {
      'properties' => {
        'station' => 'KSMO',
        'timestamp' => '2025-10-23T12:00:00Z',
        'temperature' => { 'value' => 20.0 },
        'textDescription' => 'Sunny',
        'windSpeed' => { 'value' => 10.0 },
        'windDirection' => 180,
        'relativeHumidity' => { 'value' => 50.0 },
        'barometricPressure' => { 'value' => 1013.25 }
      }
    }
    extended_forecast = {
      'properties' => {
        'periods' => []
      }
    }

    result = @service.send(:format_weather_data, @valid_zip, coords, current_weather, extended_forecast)

    assert_equal @valid_zip, result[:zip_code]
    assert_equal 'Beverly Hills', result[:city]
    assert_equal 'CA', result[:state]
    assert_equal 'Beverly Hills, CA', result[:location_name]
    assert_equal 'KSMO', result[:station]
    assert_equal 'Sunny', result[:description]
    assert_equal 20.0, result[:temperature][:celsius]
    assert_equal 68.0, result[:temperature][:fahrenheit]
    assert_equal 50.0, result[:humidity]
    assert_equal 10.0, result[:wind_speed]
    assert_equal false, result[:from_cache]
  end

  test "group_forecast_by_day groups periods correctly" do
    periods = [
      {
        'startTime' => '2025-10-23T06:00:00-07:00',
        'temperature' => 75,
        'isDaytime' => true,
        'shortForecast' => 'Sunny',
        'name' => 'Today',
        'icon' => 'https://example.com/icon.png',
        'detailedForecast' => 'Sunny skies'
      },
      {
        'startTime' => '2025-10-23T18:00:00-07:00',
        'temperature' => 60,
        'isDaytime' => false,
        'shortForecast' => 'Clear',
        'name' => 'Tonight',
        'icon' => 'https://example.com/icon.png',
        'detailedForecast' => 'Clear skies'
      }
    ]

    result = @service.send(:group_forecast_by_day, periods)

    assert_equal 1, result.length
    assert_equal 75, result[0][:high]
    assert_equal 60, result[0][:low]
    assert_equal 'Sunny', result[0][:day_forecast]
    assert_equal 'Clear', result[0][:night_forecast]
  end

  test "group_forecast_by_day limits to 6 days" do
    periods = (0..13).map do |i|
      {
        'startTime' => (Date.today + i.days).to_time.iso8601,
        'temperature' => 70,
        'isDaytime' => i.even?,
        'shortForecast' => 'Sunny',
        'name' => "Day #{i}",
        'icon' => 'https://example.com/icon.png',
        'detailedForecast' => 'Sunny skies'
      }
    end

    result = @service.send(:group_forecast_by_day, periods)

    assert_equal 6, result.length
  end

  test "celsius_to_fahrenheit converts correctly" do
    assert_equal 32.0, @service.send(:celsius_to_fahrenheit, 0)
    assert_equal 68.0, @service.send(:celsius_to_fahrenheit, 20)
    assert_equal 212.0, @service.send(:celsius_to_fahrenheit, 100)
  end

  test "celsius_to_fahrenheit returns nil for nil input" do
    assert_nil @service.send(:celsius_to_fahrenheit, nil)
  end

  test "returns error hash when zip code not found" do
    stub_request(:get, "https://api.zippopotam.us/us/#{@invalid_zip}")
      .to_return(status: 404, body: '')

    result = @service.get_by_zip(@invalid_zip)

    assert result[:error]
    assert_equal "ZIP code not found", result[:error]
  end

  test "returns error hash when NWS API fails" do
    stub_geocoding_api(@valid_zip)
    stub_request(:get, %r{https://api.weather.gov/points/.*})
      .to_return(status: 500, body: '')

    result = @service.get_by_zip(@valid_zip)

    assert result[:error]
    assert_match(/Failed to get weather station info/, result[:error])
  end

  test "handles exceptions gracefully" do
    stub_geocoding_api(@valid_zip)
    stub_request(:get, %r{https://api.weather.gov/points/.*})
      .to_raise(StandardError.new("Unexpected error"))

    result = @service.get_by_zip(@valid_zip)

    assert result[:error]
    assert_match(/An error occurred/, result[:error])
  end

  private

  def stub_geocoding_api(zip_code)
    stub_request(:get, "https://api.zippopotam.us/us/#{zip_code}")
      .to_return(
        status: 200,
        body: {
          'places' => [
            {
              'place name' => 'Beverly Hills',
              'state abbreviation' => 'CA',
              'latitude' => '34.0901',
              'longitude' => '-118.4065'
            }
          ]
        }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  def stub_nws_points_api
    stub_request(:get, %r{https://api.weather.gov/points/.*})
      .to_return(
        status: 200,
        body: {
          'properties' => {
            'observationStations' => 'https://api.weather.gov/gridpoints/LOX/150,50/stations',
            'forecast' => 'https://api.weather.gov/gridpoints/LOX/150,50/forecast'
          }
        }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  def stub_nws_stations_api
    stub_request(:get, %r{https://api.weather.gov/gridpoints/.*/stations})
      .to_return(
        status: 200,
        body: {
          'features' => [
            {
              'id' => 'https://api.weather.gov/stations/KSMO'
            }
          ]
        }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  def stub_nws_observations_api
    stub_request(:get, %r{https://api.weather.gov/stations/.*/observations/latest})
      .to_return(
        status: 200,
        body: {
          'properties' => {
            'station' => 'KSMO',
            'timestamp' => '2025-10-23T12:00:00Z',
            'temperature' => { 'value' => 20.0 },
            'textDescription' => 'Sunny',
            'windSpeed' => { 'value' => 10.0 },
            'windDirection' => 180,
            'relativeHumidity' => { 'value' => 50.0 },
            'barometricPressure' => { 'value' => 1013.25 }
          }
        }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  def stub_nws_forecast_api
    stub_request(:get, %r{https://api.weather.gov/gridpoints/.*/forecast})
      .to_return(
        status: 200,
        body: {
          'properties' => {
            'periods' => [
              {
                'startTime' => '2025-10-23T06:00:00-07:00',
                'temperature' => 75,
                'isDaytime' => true,
                'shortForecast' => 'Sunny',
                'name' => 'Today',
                'icon' => 'https://api.weather.gov/icons/land/day/skc',
                'detailedForecast' => 'Sunny skies'
              },
              {
                'startTime' => '2025-10-23T18:00:00-07:00',
                'temperature' => 60,
                'isDaytime' => false,
                'shortForecast' => 'Clear',
                'name' => 'Tonight',
                'icon' => 'https://api.weather.gov/icons/land/night/skc',
                'detailedForecast' => 'Clear skies'
              }
            ]
          }
        }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end
end
