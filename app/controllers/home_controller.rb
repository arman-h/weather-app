class HomeController < ApplicationController
  def index
  end

  def forecast
    zip = forecast_params[:zip]&.strip

    if zip.blank?
      flash[:alert] = "Please enter a ZIP code"
      return redirect_to root_path
    end

    unless valid_zip?(zip)
      flash[:alert] = "Please enter a valid 5-digit ZIP code"
      return redirect_to root_path
    end

    @weather_data = WeatherService.get_by_zip(zip)

    if @weather_data[:error]
      flash[:alert] = "Unable to fetch forecast: #{@weather_data[:error]}"
      return redirect_to root_path
    end

    render :forecast
  end

  private

  def forecast_params
    params.permit(
      :zip,
      # not used, just to silence the warnings
      :authenticity_token,
      :commit
    )
  end

  def valid_zip?(zip)
    zip.match?(/^\d{5}$/)
  end
end
