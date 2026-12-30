//
//  Media+SP3+SVG.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation

public extension Media.SP3 {
    // swiftlint:disable:next type_body_length
    enum SVG: StaticMedia {
        public typealias RawValue = String

        case Album
        case Area
        case Arrow
        case Asari
        case Atama
        case Bankara
        case Battle
        case BattleOn
        case BigRun
        case Boss
        case Buki
        case Catalog
        case Challenge
        case Coop
        case CoopOn
        case Event
        case Fest
        case Fuku
        case Gesotown
        case GesotownCoin
        case GesotownItemBg
        case GoldIkura
        case HelpedOcto
        case HelpedSquid
        case Hero
        case Himedrone
        case History
        case Hoko
        case HolpenOcto
        case HolpenSquid
        case Home
        case HomeOn
        case IcCrown
        case Ikura
        case Ink00
        case Islocked
        case Isvcenabled
        case Kutsu
        case Mask
        case Memory
        case NewRoute
        case Private
        case Qr
        case QrCodeIcon
        case Regular
        case RightStick
        case RoomCreator
        case Schedule
        case ScheduleOn
        case Settings
        case SideOrder
        case Stage
        case TapeGray
        case TapeSub
        case TeamContest
        case TitleBg
        case Tri
        case Wave
        case WaveBg
        case Work
        case X
        case XCrown
        case Xranking
        case XrankingTitleIcon
        case Yagura

        public static let allCases: AllCases = [
            .Album,
            .Area,
            .Arrow,
            .Asari,
            .Atama,
            .Bankara,
            .Battle,
            .BattleOn,
            .BigRun,
            .Boss,
            .Buki,
            .Catalog,
            .Challenge,
            .Coop,
            .CoopOn,
            .Event,
            .Fest,
            .Fuku,
            .Gesotown,
            .GesotownCoin,
            .GesotownItemBg,
            .GoldIkura,
            .HelpedOcto,
            .HelpedSquid,
            .Hero,
            .Himedrone,
            .History,
            .Hoko,
            .HolpenOcto,
            .HolpenSquid,
            .Home,
            .HomeOn,
            .IcCrown,
            .Ikura,
            .Ink00,
            .Islocked,
            .Isvcenabled,
            .Kutsu,
            .Mask,
            .Memory,
            .NewRoute,
            .Private,
            .Qr,
            .QrCodeIcon,
            .Regular,
            .RightStick,
            .RoomCreator,
            .Schedule,
            .ScheduleOn,
            .Settings,
            .SideOrder,
            .Stage,
            .TapeGray,
            .TapeSub,
            .TeamContest,
            .TitleBg,
            .Tri,
            .Wave,
            .WaveBg,
            .Work,
            .X,
            .XCrown,
            .Xranking,
            .XrankingTitleIcon,
            .Yagura,
        ]

        public var rawValue: RawValue {
            switch self {
            case .Album:
                "album.svg"
            case .Area:
                "area.svg"
            case .Arrow:
                "arrow.svg"
            case .Asari:
                "asari.svg"
            case .Atama:
                "atama.svg"
            case .Bankara:
                "bankara.svg"
            case .Battle:
                "battle.svg"
            case .BattleOn:
                "battle--on.svg"
            case .BigRun:
                "big_run.svg"
            case .Boss:
                "boss.svg"
            case .Buki:
                "buki.svg"
            case .Catalog:
                "catalog.svg"
            case .Challenge:
                "challenge.svg"
            case .Coop:
                "coop.svg"
            case .CoopOn:
                "coop--on.svg"
            case .Event:
                "event.svg"
            case .Fest:
                "fest.svg"
            case .Fuku:
                "fuku.svg"
            case .Gesotown:
                "gesotown.svg"
            case .GesotownCoin:
                "gesotown-coin.svg"
            case .GesotownItemBg:
                "gesotown-item-bg.svg"
            case .GoldIkura:
                "gold-ikura.svg"
            case .HelpedOcto:
                "helped-octo.svg"
            case .HelpedSquid:
                "helped-squid.svg"
            case .Hero:
                "hero.svg"
            case .Himedrone:
                "himeDrone.svg"
            case .History:
                "history.svg"
            case .Hoko:
                "hoko.svg"
            case .HolpenOcto:
                "holpen-octo.svg"
            case .HolpenSquid:
                "holpen-squid.svg"
            case .Home:
                "home.svg"
            case .HomeOn:
                "home--on.svg"
            case .IcCrown:
                "ic_crown.svg"
            case .Ikura:
                "ikura.svg"
            case .Ink00:
                "ink_00.svg"
            case .Islocked:
                "isLocked.svg"
            case .Isvcenabled:
                "isVcEnabled.svg"
            case .Kutsu:
                "kutsu.svg"
            case .Mask:
                "mask.svg"
            case .Memory:
                "memory.svg"
            case .NewRoute:
                "new-route.svg"
            case .Private:
                "private.svg"
            case .Qr:
                "qr.svg"
            case .QrCodeIcon:
                "qr-code-icon.svg"
            case .Regular:
                "regular.svg"
            case .RightStick:
                "right_stick.svg"
            case .RoomCreator:
                "room-creator.svg"
            case .Schedule:
                "schedule.svg"
            case .ScheduleOn:
                "schedule--on.svg"
            case .Settings:
                "settings.svg"
            case .SideOrder:
                "side-order.svg"
            case .Stage:
                "stage.svg"
            case .TapeGray:
                "tape_gray.svg"
            case .TapeSub:
                "tape_sub.svg"
            case .TeamContest:
                "team_contest.svg"
            case .TitleBg:
                "title_bg.svg"
            case .Tri:
                "tri.svg"
            case .Wave:
                "wave.svg"
            case .WaveBg:
                "wave-bg.svg"
            case .Work:
                "work.svg"
            case .X:
                "x.svg"
            case .XCrown:
                "x_crown.svg"
            case .Xranking:
                "xranking.svg"
            case .XrankingTitleIcon:
                "xranking-title-icon.svg"
            case .Yagura:
                "yagura.svg"
            }
        }
    }
}
