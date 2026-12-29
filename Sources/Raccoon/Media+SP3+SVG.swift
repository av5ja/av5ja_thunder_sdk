//
//  Media+SP3+SVG.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation

extension Media.SP3 {
    // swiftlint:disable:next type_body_length
    public enum SVG: StaticMedia {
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
                return "album.svg"
            case .Area:
                return "area.svg"
            case .Arrow:
                return "arrow.svg"
            case .Asari:
                return "asari.svg"
            case .Atama:
                return "atama.svg"
            case .Bankara:
                return "bankara.svg"
            case .Battle:
                return "battle.svg"
            case .BattleOn:
                return "battle--on.svg"
            case .BigRun:
                return "big_run.svg"
            case .Boss:
                return "boss.svg"
            case .Buki:
                return "buki.svg"
            case .Catalog:
                return "catalog.svg"
            case .Challenge:
                return "challenge.svg"
            case .Coop:
                return "coop.svg"
            case .CoopOn:
                return "coop--on.svg"
            case .Event:
                return "event.svg"
            case .Fest:
                return "fest.svg"
            case .Fuku:
                return "fuku.svg"
            case .Gesotown:
                return "gesotown.svg"
            case .GesotownCoin:
                return "gesotown-coin.svg"
            case .GesotownItemBg:
                return "gesotown-item-bg.svg"
            case .GoldIkura:
                return "gold-ikura.svg"
            case .HelpedOcto:
                return "helped-octo.svg"
            case .HelpedSquid:
                return "helped-squid.svg"
            case .Hero:
                return "hero.svg"
            case .Himedrone:
                return "himeDrone.svg"
            case .History:
                return "history.svg"
            case .Hoko:
                return "hoko.svg"
            case .HolpenOcto:
                return "holpen-octo.svg"
            case .HolpenSquid:
                return "holpen-squid.svg"
            case .Home:
                return "home.svg"
            case .HomeOn:
                return "home--on.svg"
            case .IcCrown:
                return "ic_crown.svg"
            case .Ikura:
                return "ikura.svg"
            case .Ink00:
                return "ink_00.svg"
            case .Islocked:
                return "isLocked.svg"
            case .Isvcenabled:
                return "isVcEnabled.svg"
            case .Kutsu:
                return "kutsu.svg"
            case .Mask:
                return "mask.svg"
            case .Memory:
                return "memory.svg"
            case .NewRoute:
                return "new-route.svg"
            case .Private:
                return "private.svg"
            case .Qr:
                return "qr.svg"
            case .QrCodeIcon:
                return "qr-code-icon.svg"
            case .Regular:
                return "regular.svg"
            case .RightStick:
                return "right_stick.svg"
            case .RoomCreator:
                return "room-creator.svg"
            case .Schedule:
                return "schedule.svg"
            case .ScheduleOn:
                return "schedule--on.svg"
            case .Settings:
                return "settings.svg"
            case .SideOrder:
                return "side-order.svg"
            case .Stage:
                return "stage.svg"
            case .TapeGray:
                return "tape_gray.svg"
            case .TapeSub:
                return "tape_sub.svg"
            case .TeamContest:
                return "team_contest.svg"
            case .TitleBg:
                return "title_bg.svg"
            case .Tri:
                return "tri.svg"
            case .Wave:
                return "wave.svg"
            case .WaveBg:
                return "wave-bg.svg"
            case .Work:
                return "work.svg"
            case .X:
                return "x.svg"
            case .XCrown:
                return "x_crown.svg"
            case .Xranking:
                return "xranking.svg"
            case .XrankingTitleIcon:
                return "xranking-title-icon.svg"
            case .Yagura:
                return "yagura.svg"
            }
        }
    }
}
