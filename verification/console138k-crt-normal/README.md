# Console138K用 CRT 通常版

[TangCore-Console138K-CRT-normal.zip](TangCore-Console138K-CRT-normal.zip) にBL616 firmwareとNES・SNESのFPGAイメージ、各ファイルのSHA-256（SHA256SUMS）を収録しています。実機試験を完了した評価版 d27859c を基に、BL616の評価用計測とログを外しました。今回の通常版firmwareの検証はPC上で行いました。

| 対象 | 元になるコミット | 収録ファイルのSHA-256 |
| --- | --- | --- |
| firmware-bl616 | 2d026d3a09d6cb078b68d99c5d876b8c3ed63c7f | cb109dd342a21091356911c7b6b4498b0848fa6bce5224701ff15c021cf14c1b |
| nestang | 0191367ef917c2da124927e8644f591f4906d97a | 27bb3bc89d195a9ceb67b1511efdb93cc6f3a7e3b09042a62be65cd4ec94eb2b |
| snestang | a185d3df9081f344176898f22852d02cf4837426 | 43faab389c7acefa3d19153bc6c600d344ec3f1eaaa926b5de17e4eef200cb75 |

## 表示と保存

OSD2で輝度連動走査線、蛍光体Mask、Gamma、白色点、Vignette、丸角、水平の色にじみ、四辺のOverscanを調整できます。STARTでROM ID、SAVE READ、LOADED FROM、FRAME ACKを表示します。ROM別の保存、RESET、保存結果の表示、設定反映の再送に対応しています。

## ビルドと検証

Console138K・BL616のUI16構成で、通常版の設定は次のとおりです。Bouffalo SDKとRISC-V用コンパイラを指定してfirmware-bl616を構成する際に使用します。

```text
-DTANG_BOARD=console138k -DCHIP=bl616 -DBOARD=bl616dk
-DUI16_SYSTEM_MENU=ON -DUI16_SD_FONT=ON -DUI16_RELIABLE_FONT=ON
-DTC_NORMAL_BUILD=ON -DUI16_UART_SELFTEST=OFF
-DTC_LAUNCH_TRACE=OFF -DTC_ROM_PROFILE=OFF
-DTC_ROM_UART=ON -DTC_ROM_SPI=ON -DTC_ROM_CPU_PIPELINE=ON
-DTC_JTAG_SPI_HZ=20000000 -DCMAKE_CXX_STANDARD=17
```

PC試験で両コアのOSD2操作、START補助表示、ROM別保存・復元、旧形式読込み時の追加項目OFF、取消し、RESET、保存失敗表示、FRAME ACKの再送と古いACKの棄却を確認しました。ROM転送はUART・SPIの模擬試験で2 MiB・4 MiBの内容一致、ACK欠落時の再送、転送失敗時の終了処理を確認しました。

BL616の実行ファイルを解析し、評価用UART出力、ROM転送時間の計測処理、SDへの起動計測ログ出力が組み込まれていないことを確認しました。NES・SNESにはGowin 1.9.12.04で配置配線した評価版の実機試験済みイメージを使用し、それぞれSHA-256を照合しました。
