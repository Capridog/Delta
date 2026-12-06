# SPDX-License-Identifier: AGPL-3.0-only
# Include only production prototype sources, never standalone test entry points.
require 'xcodeproj'

project = Xcodeproj::Project.open('Delta.xcodeproj')
targets = project.targets.select { |t| t.name == 'Delta' && t.product_type == 'com.apple.product-type.application' }
abort 'Expected exactly one Delta application target' unless targets.size == 1
target = targets.first
group = project.main_group.groups.find { |g| g.display_name == 'Experimental Netplay' }
abort 'Experimental Netplay group already exists; apply only to a clean checkout' if group
group = project.main_group.new_group('Experimental Netplay', 'Netplay')
sources = %w[
  N64FrameGate.swift N64InputPacket.swift N64TCPTransport.swift
  N64LANDiscovery.swift N64RoomHandshake.swift N64HandshakeExchange.swift
  N64HandshakeChannel.swift N64ProtectedRecords.swift N64SecureTransport.swift
  N64Lobby.swift N64LobbyView.swift N64SessionDriver.swift
  N64BridgeSnapshot.swift N64FrameBatch.swift N64FrameMailbox.swift N64NativeFrameAdapter.swift
  N64TwoPlayerSession.swift N64Compatibility.swift N64LaunchBarrier.swift N64RoomConnection.swift
  N64NearbyRooms.swift N64RoomBrowserView.swift N64RoomFlow.swift
  N64NativeSessionLifecycle.swift N64DeviceTestEntry.swift
]
sources.each do |name|
  abort "Missing source: Netplay/#{name}" unless File.file?(File.join('Netplay', name))
  reference = group.new_file(name)
  target.source_build_phase.add_file_reference(reference, true)
end
project.save
puts "Added #{sources.count} experimental netplay sources to Delta application target (no activation)"
