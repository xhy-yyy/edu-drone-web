#include "Basic.hpp"
#include "drv_Uart7.hpp"
#include "Commulink.hpp"

#include "FreeRTOS.h"
#include "event_groups.h"
#include "semphr.h"
#include "message_buffer.h"
#include <stdio.h>
#include <string.h>

#include "drv_Uart8.hpp"
#include "Parameters.hpp"

//发送互斥锁
static SemaphoreHandle_t TxSemphr;
//USB发送消息缓冲区
#define TxStreamBufferSize 1024
#define TxBufferSize 64
Static_AXIDMABuf uint8_t TxBuffer[TxBufferSize];
static MessageBufferHandle_t TxStreamBuffer;
static bool TxCompleted = true;
//发送完成标志
static EventGroupHandle_t events = xEventGroupCreate();

//接收互斥锁
static SemaphoreHandle_t RxSemphr;
//接收缓冲区
#define RxStreamBufferSize 1024
static StreamBufferHandle_t RxStreamBuffer;

static inline void StartSend( const uint8_t* buf, uint16_t len )
{
	//清空发送完成标志
	TxCompleted = false;
	xEventGroupClearBits( events, (1<<0) );
	//关闭串口DMA发送
	UART7->CR3 &= ~(1<<7);
	UART7->CR1 &= ~(1<<6);
	//清空DMA状态
	DMA2->LIFCR = (1<<21) | (1<<20)  | (1<<19)  | (1<<18)  | (1<<16);
	//设置DMA存储器地址
	DMA2_Stream2->M0AR = (uint32_t)buf;
	//清空Uart状态
 	UART7->ICR = (1<<6);
	//设置DMA传输数量
	DMA2_Stream2->NDTR = len;
	//使能DMA
	DMA2_Stream2->CR |= (1<<0);
	//打开串口DMA发送
	UART7->CR3 |= (1<<7);
//	UART7->CR1 |= (1<<6);
}

static inline void setBaudRate( uint32_t baud )
{
	UART7->CR1 &= ~( (1<<3) );
	UART7->CR1 &= ~(1<<0);
	UART7->BRR = USART234578CLK / baud;
	UART7->CR1 |= (1<<3) | (1<<0);
}

typedef enum 
{
	BLE_BaudRate_9600 = 1,
	BLE_BaudRate_19200,
	BLE_BaudRate_39400,
	BLE_BaudRate_57600,
	BLE_BaudRate_115200,
	BLE_BaudRate_256000,
	BLE_BaudRate_512000,
	BLE_BaudRate_230400,
	BLE_BaudRate_460800,
	BLE_BaudRate_1000000,
	BLE_BaudRate_31250,
	BLE_BaudRate_2400,
	BLE_BaudRate_4800,
	
	BLE_BaudRate_MAX,
}_eBLEBaudRate;

const uint32_t BLE_BaudRate[BLE_BaudRate_MAX] = 
{ 	//KT6368A波特率配置信息
	0, 9600, 19200, 39400, 57600, 115200, 256000, 
	512000, 230400, 460800, 1000000, 31250, 2400, 4800
};
static uint32_t hashUID(uint32_t uid) 
{	// 一个简单的哈希函数，用于混淆输入的UID
    uid = ((uid >> 16) ^ uid) * 0x45d9f3b;
    uid = ((uid >> 16) ^ uid) * 0x45d9f3b;
    uid = (uid >> 16) ^ uid;
    return uid;
}

static uint32_t combineUIDs(uint32_t uid1, uint32_t uid2, uint32_t uid3) 
{
    // 对每个UID进行哈希处理
    uint32_t hashed_uid1 = hashUID(uid1);
    uint32_t hashed_uid2 = hashUID(uid2);
    uint32_t hashed_uid3 = hashUID(uid3);

    // 取每个哈希后的UID的部分位进行组合
    uint32_t combinedID = (hashed_uid1 & 0x3FF) ^ ((hashed_uid2 & 0x3FF) << 10) ^ ((hashed_uid3 & 0x3FF) << 20);

    return combinedID;
}

//void init_remotecontrol_ble(void) 
//{	// 遥控蓝牙配置
//	uint8_t AT_Buff[100];
//	uint8_t BLERxd[100];
//	
//	TIME overtime;
//	/* 遍历蓝牙当前波特率 */
//	uint8_t BaudRate = BLE_BaudRate_9600;
//	for(; BaudRate < BLE_BaudRate_MAX; BaudRate++) 
//	{
//		SetBaudRate_Uart7(BLE_BaudRate[BaudRate], -1, -1);
//		
//		memset((uint8_t *)BLERxd, 0, 100);
//		sprintf((char *)AT_Buff, "AT+QT\r\n");
//		Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//		
//		uint8_t data = 0;
//		uint8_t step = 0;
//		uint8_t length = 0;
//		
//		overtime = TIME::now();
//		while(1) {
//			length = Read_Uart7(&data, 1, 0.5, 0.5);
//			if(length == 0) {
//				goto find;
//			}
//			
//			if(overtime.get_pass_time() >= 0.5) 
//			{
//				goto find;
//			}
//			
//			if(step == 0) {
//				if(data == 'Q') {
//					step++;
//				} else {
//					step = 0;
//				}
//			} else if(step == 1) {
//				if(data == 'T') {
//					sprintf((char *)AT_Buff, "AT+CW\r\n");
//					Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//					os_delay(0.1);
//					sprintf((char *)&AT_Buff, "AT+CZ\r\n");
//					Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//					os_delay(5);
//					goto init;
//				}
//			}
//		}
//		
//find:
//		if(BaudRate == BLE_BaudRate_MAX - 1)
//			BaudRate = BLE_BaudRate_9600;
//		step = 0;
//		data = 0;
//		length = 0;
//	}
//init:	
//	//初始化蓝牙KT6368A
////	__IO uint32_t uid = (*(__IO uint32_t*)(0x1FF1E800) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 4) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 8) >> 1);
//	__IO uint32_t uid = combineUIDs(*(__IO uint32_t*)(0x1FF1E800), *(__IO uint32_t*)(0x1FF1E800 + 4), *(__IO uint32_t*)(0x1FF1E800 + 8));
//	SetBaudRate_Uart7(BLE_BaudRate[BLE_BaudRate_115200], -1, -1);
//	
//	uint8_t *uid_buff = (uint8_t *)&uid;
//	sprintf((char *)&AT_Buff, "AT+B501\r\n");
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(0.05);
//	sprintf((char *)&AT_Buff, "AT+B401\r\n");
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(0.05);
//	sprintf((char *)&AT_Buff, "AT+BN%.2x%.2x%.2x%.2x%.2x%.2x\r\n", uid_buff[0], uid_buff[1], uid_buff[2], uid_buff[3], 0x68, 0x63);
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(0.05);
//	sprintf((char *)&AT_Buff, "AT+BMAC-%.4x%.8x\r\n", 0x6368, uid);
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(0.05);
//	sprintf((char *)&AT_Buff, "AT+CT%.2d\r\n", BLE_BaudRate_460800);
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(1);
//	sprintf((char *)&AT_Buff, "AT+CZ\r\n");
//	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
//	os_delay(0.01);
//	
//	SetBaudRate_Uart7(BLE_BaudRate[BLE_BaudRate_460800], -1, -1);
//}

struct __attribute__((aligned(8))) BleSecBootCfg
{
	uint32_t pin_set[2];
	uint32_t pin_code[2];
	uint32_t pin_len[2];
	uint32_t name_set[2];
	uint32_t name_w0[2];
	uint32_t name_w1[2];
	uint32_t name_w2[2];
};
static_assert(sizeof(BleSecBootCfg) == 7 * sizeof(uint64_t), "BleSecBootCfg size mismatch");

static bool is_valid_ble_char(char c)
{
	return (c >= '0' && c <= '9') ||
	       (c >= 'A' && c <= 'Z') ||
	       (c >= 'a' && c <= 'z') ||
	       c == '-' || c == '_';
}

static void unpack_ble_custom_name(const BleSecBootCfg& cfg, char out[12])
{
	memset(out, 0, 12);
	if( cfg.name_set[0] == 0 )
		return;
	uint8_t raw[12];
	memcpy(raw + 0, &cfg.name_w0[0], 4);
	memcpy(raw + 4, &cfg.name_w1[0], 4);
	memcpy(raw + 8, &cfg.name_w2[0], 4);
	uint8_t len = 0;
	for( uint8_t i = 0; i < 11; ++i )
	{
		char c = (char)raw[i];
		if( c == '\0' )
			break;
		if( !is_valid_ble_char(c) )
		{
			out[0] = '\0';
			return;
		}
		out[len++] = c;
	}
	out[len] = '\0';
}

void apply_polygon_ble_name(const char* custom_suffix)
{
	uint8_t AT_Buff[40];
	__IO uint32_t uid = (*(__IO uint32_t*)(0x1FF1E800) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 4) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 8) >> 1);
	if( custom_suffix != 0 && custom_suffix[0] != '\0' )
	{
		sprintf((char *)AT_Buff, "AT+BMPZ-%.11s\r\n", custom_suffix);
		Write_Uart7(AT_Buff, strlen((char *)AT_Buff), -1, -1);
		os_delay(0.03);
		sprintf((char *)AT_Buff, "AT+BDPZ-%.11s\r\n", custom_suffix);
		Write_Uart7(AT_Buff, strlen((char *)AT_Buff), -1, -1);
		os_delay(0.03);
	}
	else
	{
		sprintf((char *)AT_Buff, "AT+BMPZ-%.4x%.8x\r\n", 0x6368, uid);
		Write_Uart7(AT_Buff, strlen((char *)AT_Buff), -1, -1);
		os_delay(0.03);
		sprintf((char *)AT_Buff, "AT+BDPZ-%.4x%.8x\r\n", 0x6368, uid);
		Write_Uart7(AT_Buff, strlen((char *)AT_Buff), -1, -1);
		os_delay(0.03);
	}
	sprintf((char *)AT_Buff, "AT+CZ\r\n");
	Write_Uart7(AT_Buff, strlen((char *)AT_Buff), -1, -1);
	os_delay(0.03);
}

void init_polygon_ble(void) 
{	// 编程台蓝牙配置
	uint8_t AT_Buff[30];
	uint8_t BLERxd[100];
	
	
	TIME overtime;
	/* 遍历蓝牙当前波特率 */
	uint8_t BaudRate = BLE_BaudRate_9600;
	for(; BaudRate < BLE_BaudRate_MAX; BaudRate++) 
	{
		SetBaudRate_Uart7(BLE_BaudRate[BaudRate], -1, -1);
		
		memset((uint8_t *)BLERxd, 0, 100);
		sprintf((char *)AT_Buff, "AT+QT\r\n");
		Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
		
		uint8_t data = 0;
		uint8_t step = 0;
		uint8_t length = 0;
		
		overtime = TIME::now();
		while(1) {
			length = Read_Uart7(&data, 1, 0.5, 0.5);
			if(length == 0) {
				goto find;
			}
			
			if(overtime.get_pass_time() >= 0.5) 
			{
				goto find;
			}
			
			if(step == 0) {
				if(data == 'Q') {
					step++;
				} else {
					step = 0;
				}
			} else if(step == 1) {
				if(data == 'T') {
					sprintf((char *)AT_Buff, "AT+CW\r\n");
					Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
					os_delay(0.1);
					sprintf((char *)&AT_Buff, "AT+CZ\r\n");
					Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
					os_delay(5);
					goto init;
				}
			}
		}
		
find:
		if(BaudRate == BLE_BaudRate_MAX - 1)
			BaudRate = BLE_BaudRate_9600;
		step = 0;
		data = 0;
		length = 0;
	}
init:	
	SetBaudRate_Uart7(BLE_BaudRate[BLE_BaudRate_115200], -1, -1);
	//初始化蓝牙KT6368A
	__IO uint32_t uid = (*(__IO uint32_t*)(0x1FF1E800) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 4) >> 1) + (*(__IO uint32_t*)(0x1FF1E800 + 8) >> 1);
	
	sprintf((char *)&AT_Buff, "AT+UT00\r\n");
	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	os_delay(0.01);
	sprintf((char *)&AT_Buff, "AT+U1FF01\r\n");
	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	os_delay(0.01);
	uint8_t *uid_buff = (uint8_t *)&uid;
	sprintf((char *)&AT_Buff, "AT+BN%.2x%.2x%.2x%.2x%.2x%.2x\r\n", uid_buff[0], uid_buff[1], uid_buff[2], uid_buff[3], 0x68, 0x63);
	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	os_delay(0.01);
	sprintf((char *)&AT_Buff, "AT+B401\r\n");	//BLE  1打开0关闭
	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	os_delay(0.01);
	sprintf((char *)&AT_Buff, "AT+B500\r\n");	//SPP	1打开0关闭
	Write_Uart7(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	os_delay(0.01);
	
	char custom_suffix[12] = {0};
	TIME wait_init = TIME::now();
	while( !getInitializationCompleted() && wait_init.get_pass_time() < 1.5 )
		os_delay(0.02);
	if( getInitializationCompleted() )
	{
		__attribute__((aligned(8))) static BleSecBootCfg ble_cfg;
		memset(&ble_cfg, 0, sizeof(ble_cfg));
		if( ReadParamGroup("BleSec", (uint64_t*)&ble_cfg, 0, 0.2) == PR_OK )
			unpack_ble_custom_name(ble_cfg, custom_suffix);
	}
	apply_polygon_ble_name(custom_suffix);
}

void init_drv_Uart7()
{
	/*端口初始化*/
		TxSemphr = xSemaphoreCreateRecursiveMutex();
		RxSemphr = xSemaphoreCreateMutex();
		//发送缓冲区
		TxStreamBuffer = xTxMessageBufferCreate( TxStreamBufferSize , 1 );
		//接收缓冲区
		RxStreamBuffer = xStreamBufferCreate( RxStreamBufferSize , 1 );
	/*端口初始化*/
	
	/*GPIO初始化*/
		//PE8(Uart7 TX) PE7(Uart7 RX)
	
		//打开GPIOE时钟
		RCC->AHB4ENR|=(1<<4);
		os_delay(1e-2);
	
		//复用功能 TX推挽 RX开漏上拉
		GPIOE->OTYPER |= (1<<7);
		set_register( GPIOE->PUPDR, 0b01, 7*2 , 2 );
		set_register( GPIOE->AFR[1], 7, 8*4-32, 4 );
		set_register( GPIOE->AFR[0], 7, 7*4, 4 );
		set_register( GPIOE->MODER, 0b10, 8*2, 2);
		set_register( GPIOE->MODER, 0b10, 7*2, 2);		
	/*GPIO初始化*/
	
	/*Uart7初始化*/
		//打开Uart7时钟
		RCC->APB1LENR|=(1<<30);
		os_delay(1e-2);
	
		UART7->CR1 = (1<<29) | (1<<26) | (1<<3) | (1<<2);
		UART7->RTOR = 10;
		UART7->CR2 = (1<<23);
		UART7->CR3 = (1<<28) | (1<<7) | (0b011<<25);		
		UART7->CR1 |= (1<<0);    //USART使能	
		setBaudRate(115200);
		NVIC_SetPriority(UART7_IRQn,5);
		NVIC_EnableIRQ(UART7_IRQn);
		xEventGroupSetBits( events, (1<<0) );
	/*Uart7初始化*/
	
	/*DMA初始化*/
		//打开DMA2时钟
		RCC->AHB1ENR |= (1<<1);
		delay(1e-5);
		
		//DMA2_Stream2 Uart7 TX
		DMA2_Stream2->PAR = (uint32_t)&UART7->TDR;
		DMAMUX1_Channel10->CCR = (80<<0);
		DMA2_Stream2->CR = (1<<20) | (0<<16) | (0<<13) | (1<<10) | (0<<9) | (0b01<<6) | (1<<4);
		DMA2_Stream2->FCR = (1<<2) | (3<<0);
		NVIC_SetPriority(DMA2_Stream2_IRQn,5);
		NVIC_EnableIRQ(DMA2_Stream2_IRQn);
	/*DMA初始化*/
	
	//注册端口
	Port UartPort;
	UartPort.write = Write_Uart7;
	UartPort.wait_sent = WaitSent_Uart7;
	UartPort.lock = Lock_Uart7;
	UartPort.unlock = Unlock_Uart7;
	UartPort.read = Read_Uart7;
	UartPort.reset_rx = ResetRx_Uart7;
	UartPort.SetBaudRate = SetBaudRate_Uart7;
	UartPort.txSpacesAvailable = Uart7_TxSpacesAvailable;
	PortRegister( 7, UartPort );
}

static void TxTCB( void *pvParameter1, uint32_t ulParameter2 )
{
	uint16_t length = xMessageBufferReceive( TxStreamBuffer, TxBuffer, TxBufferSize, 0 );
	if( length > 0 )
		StartSend( TxBuffer, length );
	else
	{
		TxCompleted = true;
		xEventGroupSetBits( events, (1<<0) );
	}
}

extern "C" void DMA2_Stream2_IRQHandler()
{
	//清空DMA状态
	DMA2->LIFCR = (1<<21) | (1<<20)  | (1<<19)  | (1<<18)  | (1<<16);
	//打开串口TC中断
	UART7->CR1 |= (1<<6);
}
extern "C" void UART7_IRQHandler()
{
	bool err = false;
	if( UART7->ISR & (1<<3) )
	{	//接收fifo溢出
		err = true;
		UART7->ICR = 1<<3;
	}
	
	BaseType_t HigherPriorityTaskWoken = pdFALSE;
	if( (UART7->ISR & (1<<11)) || (UART7->ISR & (1<<26)) )
	{	//接收中断
		UART7->ICR = 1<<11;
		
		uint8_t buf[18];
		uint8_t len = 0;
		while( ( UART7->ISR & (1<<5) ) != 0 && len<18 )
			buf[len++] = UART7->RDR;
		if( len > 0 )
			xStreamBufferSendFromISR( RxStreamBuffer , buf , len , &HigherPriorityTaskWoken );
	}
	if( (UART7->ISR & (1<<6)) )
	{	//发送完成中断
		//关闭串口DMA发送
		UART7->CR3 &= ~(1<<7);
		UART7->CR1 &= ~(1<<6);
		UART7->ICR = (1<<6);
		BaseType_t res = xTimerPendFunctionCallFromISR( TxTCB, 0, 0, &HigherPriorityTaskWoken );
		if( res != pdPASS )
			TxCompleted = true;
	}
	portYIELD_FROM_ISR(HigherPriorityTaskWoken);
}


/*串口接收函数（将要发送的数据压入缓冲区）
	data:接收数据指针
	length:要接收的数据长度（字节）
	Sync_waitTime:线程同步最大等待时间（s）
	Rc_waitTime:等待数据的最大等待时间（s）
	返回值：实际接收到的字节数
	解释:如果在指定等待时间内接收不到足够数据（接收缓冲区里没这么多数据）
				就接收尽量多的数据
*/
uint16_t Read_Uart7( uint8_t *data, uint16_t length, double Rc_waitTime, double Sync_waitTime )
{
	uint32_t Sync_waitTicks;
	if( Sync_waitTime >= 0 )
		Sync_waitTicks = Sync_waitTime*configTICK_RATE_HZ;
	else
		Sync_waitTicks = portMAX_DELAY;
	uint32_t Rc_waitTicks;
	if( Rc_waitTime >= 0 )
		Rc_waitTicks = Rc_waitTime*configTICK_RATE_HZ;
	else
		Rc_waitTicks = portMAX_DELAY;
	//获取信号量
	if( xSemaphoreTake( RxSemphr , Sync_waitTicks ) == pdTRUE )
	{	
		uint16_t rc_length = xStreamBufferReceive( RxStreamBuffer , data , length , Rc_waitTicks );
		
		//释放信号量
		xSemaphoreGive( RxSemphr );
		return rc_length;
	}
	else
		return 0;
}

/*串口发送函数（将要发送的数据压入缓冲区）
	data:要发送的数据指针
	length:要发送的数据长度（字节）
	Sync_waitTime:线程同步最大等待时间（s）
	Send_waitTime:等待缓冲区有空间的最大等待时间（s）
	返回值：实际发送的字节数
	解释：如果在指定等待时间内接收不到足够数据（发送缓冲区位置不足）
				将只发送前半段数据（只将前半段数据压入缓冲区）
*/
uint16_t Write_Uart7( const uint8_t *data, uint16_t length, double Send_waitTime, double Sync_waitTime )
{
	if(length <= 0)
		return 0;

	uint32_t Sync_waitTicks;
	if( Sync_waitTime >= 0 )
		Sync_waitTicks = Sync_waitTime*configTICK_RATE_HZ;
	else
		Sync_waitTicks = portMAX_DELAY;
	uint32_t Send_waitTicks;
	if( Send_waitTime >= 0 )
		Send_waitTicks = Send_waitTime*configTICK_RATE_HZ;
	else
		Send_waitTicks = portMAX_DELAY;
	//获取信号量
	if( xSemaphoreTakeRecursive( TxSemphr , Sync_waitTicks ) == pdTRUE )
	{	
		uint16_t data_sent = xMessageBufferSend( TxStreamBuffer, data, length, Send_waitTicks );
		if( TxCompleted )
		{
			//USB空闲可发送
			uint16_t sd_length;
			sd_length = xMessageBufferReceive( TxStreamBuffer, TxBuffer, TxBufferSize, 0 );
			if( sd_length > 0 )
				StartSend( TxBuffer, sd_length );			
		}
		//释放信号量
		xSemaphoreGiveRecursive( TxSemphr );
		return data_sent;
	}
	else
		return 0;
}

/*发送上锁
	上锁保证数据连续性
	上锁之后必须解锁
*/
bool Lock_Uart7( double Sync_waitTime )
{
	uint32_t Sync_waitTicks;
	if( Sync_waitTime > 0 )
		Sync_waitTicks = Sync_waitTime*configTICK_RATE_HZ;
	else
		Sync_waitTicks = portMAX_DELAY;
	if( xSemaphoreTakeRecursive( TxSemphr , Sync_waitTicks ) == pdTRUE )
		return true;
	return false;
}
void Unlock_Uart7()
{
	xSemaphoreGiveRecursive( TxSemphr );
}

/*清空接收缓冲区
	Sync_waitTime:线程同步最大等待时间（s）
*/
bool ResetRx_Uart7( double Sync_waitTime )
{
	uint32_t Sync_waitTicks;
	if( Sync_waitTime >= 0 )
		Sync_waitTicks = Sync_waitTime*configTICK_RATE_HZ;
	else
		Sync_waitTicks = portMAX_DELAY;
	//获取信号量
	if( xSemaphoreTake( RxSemphr , Sync_waitTicks ) == pdTRUE )
	{
		xStreamBufferReset(RxStreamBuffer);
		xSemaphoreGive(RxSemphr);
		return true;
	}
	return false;
}

/*等待发送完成
	waitTime:最大等待时间（s）
*/
bool WaitSent_Uart7( double waitTime )
{
	uint32_t waitTicks;
	if( waitTime >= 0 )
		waitTicks = waitTime*configTICK_RATE_HZ;
	else
		waitTicks = portMAX_DELAY;
	EventBits_t rtbits = xEventGroupWaitBits( events, (1<<0), pdFALSE, pdTRUE, waitTicks );
	if( rtbits == (1<<0) )
		return true;
	return false;
}

/*更改波特率
	baud_rate:波特率
	Send_waitTime:等待发送完成的最大等待时间（s）
	Sync_waitTime:线程同步最大等待时间（s）
*/
bool SetBaudRate_Uart7( uint32_t baud_rate, double Send_waitTime, double Sync_waitTime )
{
	uint32_t Sync_waitTicks;
	if( Sync_waitTime >= 0 )
		Sync_waitTicks = Sync_waitTime*configTICK_RATE_HZ;
	else
		Sync_waitTicks = portMAX_DELAY;
	uint32_t Send_waitTicks;
	
	if( Send_waitTime >= 0 )
		Send_waitTicks = Send_waitTime*configTICK_RATE_HZ;
	else
		Send_waitTicks = portMAX_DELAY;
	//获取信号量
	if( xSemaphoreTakeRecursive( TxSemphr , Sync_waitTicks ) == pdTRUE )
	{	
		EventBits_t rtbits = xEventGroupWaitBits( events, (1<<0), pdFALSE, pdTRUE, Send_waitTicks );
		bool result = false;
		if( rtbits == (1<<0) )
		{
			setBaudRate(baud_rate);
			result = true;
		}
		xSemaphoreGiveRecursive( TxSemphr );
		return result;
	}
	return false;
}

//获取缓冲区剩余空间
uint16_t Uart7_TxSpacesAvailable()
{
	return xMessageBufferSpaceAvailable(TxStreamBuffer);
}