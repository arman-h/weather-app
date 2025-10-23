require "application_system_test_case"
require "webmock/minitest"

class WeatherForecastTest < ApplicationSystemTestCase
  WebMock.allow_net_connect!

  setup do
    @valid_zip = "90210"
    @invalid_zip = "12345"
    Rails.cache.clear
    stub_all_weather_apis(@valid_zip)
  end

  teardown do
    Rails.cache.clear
    WebMock.reset!
  end

  test "visiting the home page shows the weather form" do
    visit root_url

    assert_selector "h1", text: "Weather Forecast"
    assert_selector "input[name='zip']"
    assert_selector "input[type='submit']"
  end

  test "submitting a valid zip code displays weather forecast" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    assert_text "Weather Forecast for Beverly Hills, CA"
    assert_text @valid_zip

    assert_text "Today's Forecast"
    assert_text "Temperature"
    assert_text "68.0°F"
    assert_text "Sunny"
    assert_text "Humidity"
    assert_text "50%"

    assert_text "Forecast for the Week"

    assert_selector ".bg-green-100", text: "Live Data"
  end

  test "submitting empty zip code shows error message" do
    visit root_url

    page.execute_script("document.querySelector('input[name=zip]').removeAttribute('required')")

    fill_in "zip", with: ""
    click_button "Get Weather Forecast"

    assert_text "Please enter a ZIP code"
    assert_current_path root_path
  end

  test "submitting invalid zip code format shows error message" do
    visit root_url

    page.execute_script("document.querySelector('input[name=zip]').removeAttribute('required')")

    fill_in "zip", with: "abc123"
    click_button "Get Weather Forecast"

    assert_text "Please enter a valid 5-digit ZIP code"
    assert_current_path root_path
  end

  test "submitting zip code with less than 5 digits shows error message" do
    visit root_url

    page.execute_script("document.querySelector('input[name=zip]').removeAttribute('required')")

    fill_in "zip", with: "123"
    click_button "Get Weather Forecast"

    assert_text "Please enter a valid 5-digit ZIP code"
    assert_current_path root_path
  end

  test "cached data shows cached indicator" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    assert_selector ".bg-green-100", text: "Live Data"

    click_link "Search Again"

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    assert_selector ".bg-yellow-100", text: "Cached Data"

    assert_text "This data is cached and will be refreshed in up to 30 minutes"
  end

  test "extended forecast displays correctly" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    within("section.bg-white") do
      assert_text "High"
      assert_text "Low"
      assert_text "75°F"
      assert_text "60°F"

      assert_text "Day:"
      assert_text "Sunny"
      assert_text "Night:"
      assert_text "Clear"
    end
  end

  test "search again button returns to home page" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    assert_text "Weather Forecast for Beverly Hills, CA"

    click_link "Search Again"

    assert_current_path root_path
    assert_selector "h1", text: "Weather Forecast"
    assert_selector "input[name='zip']"
  end

  test "displays coordinates on forecast page" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    assert_text "Coordinates"
    assert_text "34.0901, -118.4065"
  end

  test "handles API errors gracefully" do
    WebMock.reset!

    stub_geocoding_api(@invalid_zip)
    stub_request(:get, %r{https://api.weather.gov/points/.*})
      .to_return(status: 500, body: "")

    visit root_url

    fill_in "zip", with: @invalid_zip
    click_button "Get Weather Forecast"

    assert_text "Unable to fetch"
    assert_current_path root_path
  end

  test "form has proper styling and placeholders" do
    visit root_url

    zip_field = find("input[name='zip']")
    submit_button = find("input[type='submit']")

    assert_equal "Enter a 5-digit ZIP code", zip_field[:placeholder]

    assert_equal "Get Weather Forecast", submit_button.value

    assert zip_field[:required]
  end

  test "responsive design shows all forecast cards" do
    visit root_url

    fill_in "zip", with: @valid_zip
    click_button "Get Weather Forecast"

    forecast_cards = all(".bg-gray-50.p-4.rounded-lg.border.border-gray-200")
    assert forecast_cards.count >= 1, "Should display at least 1 forecast card"
    assert forecast_cards.count <= 6, "Should display at most 6 forecast cards"
  end

  private

  def stub_all_weather_apis(zip_code)
    stub_geocoding_api(zip_code)
    stub_nws_points_api
    stub_nws_stations_api
    stub_nws_observations_api
    stub_nws_forecast_api
  end

  def stub_geocoding_api(zip_code)
    stub_request(:get, "https://api.zippopotam.us/us/#{zip_code}")
      .to_return(
        status: 200,
        body: {
          "places" => [
            {
              "place name" => "Beverly Hills",
              "state abbreviation" => "CA",
              "latitude" => "34.0901",
              "longitude" => "-118.4065"
            }
          ]
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  def stub_nws_points_api
    stub_request(:get, %r{https://api.weather.gov/points/.*})
      .to_return(
        status: 200,
        body: {
          "properties" => {
            "observationStations" => "https://api.weather.gov/gridpoints/LOX/150,50/stations",
            "forecast" => "https://api.weather.gov/gridpoints/LOX/150,50/forecast"
          }
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  def stub_nws_stations_api
    stub_request(:get, %r{https://api.weather.gov/gridpoints/.*/stations})
      .to_return(
        status: 200,
        body: {
          "features" => [
            {
              "id" => "https://api.weather.gov/stations/KSMO"
            }
          ]
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  def stub_nws_observations_api
    stub_request(:get, %r{https://api.weather.gov/stations/.*/observations/latest})
      .to_return(
        status: 200,
        body: {
          "properties" => {
            "station" => "KSMO",
            "timestamp" => "2025-10-23T12:00:00Z",
            "temperature" => { "value" => 20.0 },
            "textDescription" => "Sunny",
            "windSpeed" => { "value" => 10.0 },
            "windDirection" => 180,
            "relativeHumidity" => { "value" => 50.0 },
            "barometricPressure" => { "value" => 1013.25 }
          }
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  def stub_nws_forecast_api
    stub_request(:get, %r{https://api.weather.gov/gridpoints/.*/forecast})
      .to_return(
        status: 200,
        body: {
          "properties" => {
            "periods" => [
              {
                "startTime" => "2025-10-23T06:00:00-07:00",
                "temperature" => 75,
                "isDaytime" => true,
                "shortForecast" => "Sunny",
                "name" => "Today",
                "icon" => "https://api.weather.gov/icons/land/day/skc",
                "detailedForecast" => "Sunny skies"
              },
              {
                "startTime" => "2025-10-23T18:00:00-07:00",
                "temperature" => 60,
                "isDaytime" => false,
                "shortForecast" => "Clear",
                "name" => "Tonight",
                "icon" => "https://api.weather.gov/icons/land/night/skc",
                "detailedForecast" => "Clear skies"
              }
            ]
          }
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end
end
