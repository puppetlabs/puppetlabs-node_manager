# frozen_string_literal: true

require 'spec_helper'
require 'webmock/rspec'
require 'puppet/util/nc_https'

# MODULES-12109 (CWE-295): the classifier's TLS certificate must be verified
# against the CA whichever way the module authenticates.
describe Puppet::Util::Nc_https do
  let(:groups_url) { 'https://stubserver:8080/classifier-api/v1/groups' }
  let(:settings) { { 'server' => 'stubserver', 'port' => 8080 } }
  let(:http_clients) { [] }
  let(:http) { http_clients.first }

  before(:each) do
    allow(Puppet.settings).to receive(:[]).and_call_original
    allow(Puppet.settings).to receive(:[]).with('confdir').and_return(File::NULL)
    allow(Puppet.settings).to receive(:[]).with('localcacert').and_return("#{File::NULL}/ssl/certs/ca.pem")
    allow(Puppet.settings).to receive(:[]).with('hostcert').and_return("#{File::NULL}/ssl/certs/host.pem")
    allow(Puppet.settings).to receive(:[]).with('hostprivkey').and_return("#{File::NULL}/ssl/private_keys/host.pem")

    allow(File).to receive(:exist?).and_call_original
    allow(File).to receive(:exist?).with("#{File::NULL}/node_manager.yaml").and_return(false)
    allow(YAML).to receive(:load_file).with("#{File::NULL}/classifier.yaml").and_return(settings)

    allow(File).to receive(:readable?).and_call_original
    allow(File).to receive(:readable?).with(%r{/ssl/|/custom/}).and_return(true)
    allow(File).to receive(:read).and_call_original
    allow(File).to receive(:read).with(%r{/ssl/}).and_return('helloworld')
    allow(OpenSSL::X509::Certificate).to receive(:new).and_return(instance_double(OpenSSL::X509::Certificate))
    allow(OpenSSL::PKey::RSA).to receive(:new).and_return(instance_double(OpenSSL::PKey::RSA))

    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap { |client| http_clients << client }
    end

    stub_request(:get, groups_url).to_return(status: 200, body: '[]')
  end

  context 'with token authentication' do
    let(:settings) { { 'server' => 'stubserver', 'port' => 8080, 'token' => 'stubtoken' } }

    context 'when the CA certificate is readable' do
      before(:each) { described_class.new.get_groups }

      it { expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER) }
      it { expect(http.ca_file).to eq("#{File::NULL}/ssl/certs/ca.pem") }
      it { expect(http.cert).to be_nil }
      it { expect(a_request(:get, groups_url).with(headers: { 'X-Authentication' => 'stubtoken' })).to have_been_made }
    end

    context 'when localcacert is set in the settings file' do
      let(:settings) { { 'server' => 'stubserver', 'port' => 8080, 'token' => 'stubtoken', 'localcacert' => '/custom/ca.pem' } }

      before(:each) { described_class.new.get_groups }

      it { expect(http.ca_file).to eq('/custom/ca.pem') }
      it { expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER) }
    end

    context 'when the CA certificate cannot be read' do
      before(:each) do
        allow(File).to receive(:readable?).with("#{File::NULL}/ssl/certs/ca.pem").and_return(false)
      end

      it 'fails with a message naming the CA and the localcacert setting' do
        expect { described_class.new.get_groups }.to raise_error(RuntimeError, %r{Cannot read CA certificate '/dev/null/ssl/certs/ca\.pem'.*localcacert})
      end

      it 'sends nothing to the server', :aggregate_failures do
        expect { described_class.new.get_groups }.to raise_error(RuntimeError)
        expect(a_request(:any, %r{stubserver})).not_to have_been_made
      end
    end
  end

  context 'with certificate authentication' do
    before(:each) { described_class.new.get_groups }

    it { expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER) }
    it { expect(http.ca_file).to eq("#{File::NULL}/ssl/certs/ca.pem") }
    it { expect(http.cert).not_to be_nil }
    it { expect(http.key).not_to be_nil }
  end
end
