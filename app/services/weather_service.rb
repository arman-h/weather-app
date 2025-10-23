require 'net/http'
require 'json'
require 'uri'

class WeatherService
  CACHE_EXPIRATION = 30.minutes
  USER_AGENT = 'WeatherApp (contact@example.com)'

  def self.get_by_zip(zip_code)
    new.get_by_zip(zip_code)
  end

  def get_by_zip(zip_code)
    cached_data = fetch_from_cache(zip_code)
    return cached_data if cached_data

    weather_data = fetch_fresh_weather_data(zip_code)
    store_in_cache(zip_code, weather_data) unless weather_data[:error]

    weather_data
  rescue StandardError => e
    { error: "An error occurred: #{e.message}" }
  end

  private

  def fetch_from_cache(zip_code)
    cached = Rails.cache.read(cache_key(zip_code))
    return nil unless cached

    cached.merge(from_cache: true)
  end

  def store_in_cache(zip_code, data)
    Rails.cache.write(cache_key(zip_code), data, expires_in: CACHE_EXPIRATION)
  end

  def cache_key(zip_code)
    "weather_forecast:#{zip_code}"
  end

  def fetch_fresh_weather_data(zip_code)
    coords = get_coordinates_from_zip(zip_code)
    return { error: "ZIP code not found" } unless coords

    lat = coords[:lat]
    lon = coords[:lon]

    points_data = fetch_weather_grid_points(lat, lon)
    return points_data if points_data.is_a?(Hash) && points_data[:error]

    observation_stations_url = points_data.dig('properties', 'observationStations')
    current_weather = if observation_stations_url
      station_url = fetch_nearest_weather_station_url(observation_stations_url)
      if station_url && !station_url.is_a?(Hash)
        fetch_latest_observations(station_url)
      else
        {}
      end
    else
      {}
    end

    forecast_url = points_data.dig('properties', 'forecast')
    extended_forecast = if forecast_url
      fetch_extended_forecast(forecast_url)
    else
      { error: "No forecast URL found" }
    end

    return extended_forecast if extended_forecast.is_a?(Hash) && extended_forecast[:error]

    format_weather_data(zip_code, coords, current_weather, extended_forecast)
  end

  def get_coordinates_from_zip(zip_code)
    uri = URI("https://api.zippopotam.us/us/#{zip_code}")
    response = Net::HTTP.get_response(uri)

    if response.is_a?(Net::HTTPSuccess)
      data = JSON.parse(response.body)
      lat = data.dig('places', 0, 'latitude').to_f
      lon = data.dig('places', 0, 'longitude').to_f
      city = data.dig('places', 0, 'place name')
      state = data.dig('places', 0, 'state abbreviation')

      if lat != 0.0 && lon != 0.0
        return {
          lat: lat,
          lon: lon,
          city: city,
          state: state,
          location_name: "#{city}, #{state}"
        }
      end
    end

    nil
  rescue StandardError => e
    Rails.logger.error("Geocoding error: #{e.message}")
    nil
  end

  def fetch_weather_grid_points(lat, lon)
    url = "https://api.weather.gov/points/#{lat},#{lon}"
    response = make_nws_api_request(url)

    return { error: "Failed to get weather station info" } unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  def fetch_nearest_weather_station_url(observation_stations_url)
    stations_list = fetch_stations_list(observation_stations_url)
    return stations_list if stations_list.is_a?(Hash) && stations_list[:error]

    station_url = stations_list.dig('features', 0, 'id')
    return { error: "No stations available" } unless station_url

    station_url
  end

  def fetch_stations_list(stations_url)
    response = make_nws_api_request(stations_url)

    return { error: "Failed to get stations list" } unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  def fetch_latest_observations(station_url)
    url = "#{station_url}/observations/latest"
    response = make_nws_api_request(url)

    return {} unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  def fetch_extended_forecast(forecast_url)
    response = make_nws_api_request(forecast_url)

    return { error: "Failed to get extended forecast" } unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  def make_nws_api_request(url)
    uri = URI(url)
    request = Net::HTTP::Get.new(uri)
    request['User-Agent'] = USER_AGENT

    http = Net::HTTP.new(uri.hostname, uri.port)
    http.use_ssl = true
    http.request(request)
  end

  def format_weather_data(zip_code, coords, current_weather, extended_forecast)
    current_props = current_weather.dig('properties') || {}
    forecast_periods = extended_forecast.dig('properties', 'periods') || []
    daily_forecasts = group_forecast_by_day(forecast_periods)

    {
      zip_code: zip_code,
      city: coords[:city],
      state: coords[:state],
      location_name: coords[:location_name],
      location: "#{coords[:lat]}, #{coords[:lon]}",
      station: current_props['station'],
      timestamp: current_props['timestamp'],
      temperature: {
        celsius: current_props.dig('temperature', 'value'),
        fahrenheit: celsius_to_fahrenheit(current_props.dig('temperature', 'value'))
      },
      description: current_props['textDescription'],
      wind_speed: current_props.dig('windSpeed', 'value'),
      wind_direction: current_props['windDirection'],
      humidity: current_props.dig('relativeHumidity', 'value'),
      barometric_pressure: current_props.dig('barometricPressure', 'value'),
      extended_forecast: daily_forecasts,
      from_cache: false
    }
  end

  def group_forecast_by_day(periods)
    daily_data = {}

    periods.first(14).each do |period|
      date = Date.parse(period['startTime'])
      day_key = date.to_s

      daily_data[day_key] ||= {
        date: date,
        name: period['name'],
        high: nil,
        low: nil,
        icon: period['icon'],
        short_forecast: period['shortForecast'],
        detailed_forecast: period['detailedForecast']
      }

      temp = period['temperature']
      if period['isDaytime']
        daily_data[day_key][:high] = temp
        daily_data[day_key][:day_forecast] = period['shortForecast']
      else
        daily_data[day_key][:low] = temp
        daily_data[day_key][:night_forecast] = period['shortForecast']
      end
    end

    daily_data.values.first(6)
  end

  def celsius_to_fahrenheit(celsius)
    return nil unless celsius
    (celsius * 9.0 / 5.0) + 32
  end
end
