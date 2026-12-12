#
# Fluentd
#
#    Licensed under the Apache License, Version 2.0 (the "License");
#    you may not use this file except in compliance with the License.
#    You may obtain a copy of the License at
#
#        http://www.apache.org/licenses/LICENSE-2.0
#
#    Unless required by applicable law or agreed to in writing, software
#    distributed under the License is distributed on an "AS IS" BASIS,
#    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#    See the License for the specific language governing permissions and
#    limitations under the License.
#

begin
  # Temporary trace for card 612.
  WINSVC_TRACE_PATH = File.expand_path("../../winsvc-trace.log", __dir__)
  def winsvc_trace(msg)
    File.open(WINSVC_TRACE_PATH, "a") {|f| f.puts("#{Time.now.utc.strftime('%Y-%m-%dT%H:%M:%S.%L')} pid=#{Process.pid} #{msg}") }
  rescue Exception
  end
  winsvc_trace("process start ruby=#{RUBY_VERSION} argv=#{ARGV.inspect}")
  $winsvc_service_main_reached = false
  Thread.new do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    [10, 30, 60, 100].each do |sec|
      sleep([started + sec - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max)
      break if $winsvc_service_main_reached
      dump = Thread.list.map {|t| "  #{t.inspect}\n    " + (t.backtrace || []).first(40).join("\n    ") }.join("\n")
      winsvc_trace("watchdog #{sec}s: service_main not reached\n#{dump}")
    end
  end

  require 'optparse'
  require 'win32/daemon'
  require 'win32/event'
  require 'win32/registry'
  require 'serverengine'
  winsvc_trace("required win32-service=#{Gem.loaded_specs['win32-service']&.full_gem_path} daemon=#{$LOADED_FEATURES.grep(%r{win32/daemon}).inspect} thread_proc=#{Win32::Daemon.const_defined?(:ThreadProc)}")
  if File.exist?(File.expand_path("../../winsvc-blocking-wait", __dir__))
    module Windows
      module ServiceFunctions
        ffi_lib :kernel32
        attach_pfunc :WaitForMultipleObjects, %i{dword ptr int dword}, :dword, blocking: true
      end
    end
    winsvc_trace("WaitForMultipleObjects is blocking")
  end

  include Win32

  op = OptionParser.new
  opts = {service_name: nil}
  op.on('--service-name NAME', "The name of the Windows Service") {|name|
    opts[:service_name] = name
  }
  op.parse(ARGV)
  if opts[:service_name] == nil
    raise "Error: No Windows Service name set. Use '--service-name'"
  end

  def read_fluentdopt(service_name)
    Win32::Registry::HKEY_LOCAL_MACHINE.open("SYSTEM\\CurrentControlSet\\Services\\#{service_name}") do |reg|
      reg.read("fluentdopt")[1] rescue ""
    end
  end

  def service_main_start(service_name)
    ruby_path = ServerEngine.ruby_bin_path
    rubybin_dir = ruby_path[0, ruby_path.rindex("/")]
    opt = read_fluentdopt(service_name)
    # Temporary for card 612: keep the output of the supervisor.
    out = File.expand_path("../../supervisor-#{Time.now.utc.strftime('%H%M%S%L')}.log", __dir__)
    Process.spawn("\"#{rubybin_dir}/ruby.exe\" \"#{rubybin_dir}/fluentd\" #{opt} -x #{service_name}", out: out, err: [:child, :out])
  end

  class FluentdService < Daemon
    ERROR_WAIT_NO_CHILDREN = 128

    @pid = 0
    @service_name = ''

    def initialize(service_name)
      @service_name = service_name
    end

    def service_init
      winsvc_trace("service_init")
    end

    def service_main
      $winsvc_service_main_reached = true
      winsvc_trace("service_main")
      @pid = service_main_start(@service_name)
      winsvc_trace("spawned supervisor pid=#{@pid}")
      begin
        loop do
          sleep 5
          break unless running?
          raise Errno::ECHILD if Process.waitpid(@pid, Process::WNOHANG)
        end
      rescue Errno::ECHILD
        @pid = 0
        SetEvent(@@hStopEvent)
        SetTheServiceStatus.call(SERVICE_STOPPED, ERROR_WAIT_NO_CHILDREN, 0, 0)
      end
    end

    def service_stop
      winsvc_trace("service_stop")
      wait_supervisor_finished if @pid > 0
    end

    def service_paramchange
      set_event("#{@service_name}_USR2")
    end

    def service_user_defined_control(code)
      case code
      when 128
        set_event("#{@service_name}_HUP")
      when 129
        set_event("#{@service_name}_USR1")
      when 130
        set_event("#{@service_name}_CONT")
      end
    end

    private

    def set_event(event_name)
      ev = Win32::Event.open(event_name)
      ev.set
      ev.close
    end

    def repeat_set_event_several_times_until_success(event_name)
      retries = 0
      max_retries = 10
      delay_sec = 3

      begin
        set_event(event_name)
      rescue Errno::ENOENT
        # This error occurs when the supervisor process has not yet created the event.
        # If STOP is immediately executed, this state will occur.
        # Retry `set_event' to wait for the initialization of the supervisor.
        retries += 1
        raise if max_retries < retries
        sleep(delay_sec)
        retry
      end
    end

    def wait_supervisor_finished
      repeat_set_event_several_times_until_success(@service_name)
      Process.waitpid(@pid)
    end
  end

  winsvc_trace("calling mainloop")
  FluentdService.new(opts[:service_name]).mainloop
  winsvc_trace("mainloop returned")

rescue Exception => err
  winsvc_trace("exception #{err.class}: #{err.message}\n  " + (err.backtrace || []).join("\n  ")) if defined?(winsvc_trace)
  raise
end
