#include "Basic.hpp"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"

#include "FreeRTOS.h"
#include "timers.h"
#include "stm32h7xx_hal.h"

#define PullUp_Trig ( GPIOE->BSRR = (1<<13) )
#define PullDn_Trig ( GPIOE->BSRR = (1<<29) )

static uint32_t sensor_key = 0;
TIM_HandleTypeDef htim1;

static void UltrasonicTCB( void *pvParameter1, uint32_t ulParameter2 )
{
	//计算超声波测距距离
	vector3<double> position;
	position.z = ulParameter2*2e-6 * 17000.0;
	
	//更新传感器数据	
	if( position.z>1 && position.z<1000 )
	{
		//获取倾角
		Quaternion quat;
		get_Airframe_quat( &quat );
		double lean_cosin = quat.get_lean_angle_cosin();
		//更新
		position.z *= lean_cosin;
		PositionSensorUpdatePosition( default_ultrasonic_sensor_index,sensor_key, position, true );
	}
	else
		PositionSensorSetInavailable( default_ultrasonic_sensor_index,sensor_key );
}

extern "C" void TIM1_CC_IRQHandler()
{
	static uint8_t capture_edge = 0;
	BaseType_t xHigherPriorityTaskWoken = pdFALSE;
//	uint32_t SR = TIM1->SR;
//	if( SR & (1<<4) )
//	{	//捕获到高电平时间
//		uint32_t CCR4 = TIM1->CCR4;
//		xTimerPendFunctionCallFromISR( UltrasonicTCB, 0, CCR4, &xHigherPriorityTaskWoken );		
//	}
	if (__HAL_TIM_GET_FLAG(&htim1, TIM_FLAG_CC4) != RESET) {
		if (__HAL_TIM_GET_IT_SOURCE(&htim1, TIM_IT_CC4) != RESET) {
			__HAL_TIM_CLEAR_IT(&htim1, TIM_IT_CC4);
		
			if(capture_edge == 0) {
				__HAL_TIM_SET_CAPTUREPOLARITY(&htim1, TIM_CHANNEL_4, TIM_ICPOLARITY_FALLING);
				capture_edge = 1;               
					
				__HAL_TIM_SET_COUNTER(&htim1, 0);
			} else {
				__HAL_TIM_SET_CAPTUREPOLARITY(&htim1, TIM_CHANNEL_4, TIM_ICPOLARITY_RISING);
				capture_edge = 0;               
				uint32_t capture_period =  __HAL_TIM_GetCounter(&htim1);         
				xTimerPendFunctionCallFromISR( UltrasonicTCB, 0, capture_period, &xHigherPriorityTaskWoken );	
			}
		}
	}
	portYIELD_FROM_ISR(xHigherPriorityTaskWoken);
}

static TimerHandle_t UltrasonicTimer;
static void UltrasonicTimerCallback( TimerHandle_t xTimer )
{
	static uint8_t Ultrasonic_state = 0;
	switch( Ultrasonic_state )
	{
		case 0:
			//发送高电平
			PullUp_Trig;
			Ultrasonic_state = 1;
			xTimerChangePeriod( UltrasonicTimer, 1, 0 );
			break;
		case 1:
			//拉低等待
			PullDn_Trig;
			Ultrasonic_state = 0;
			xTimerChangePeriod( UltrasonicTimer, 0.1*configTICK_RATE_HZ, 0 );
			break;
	}
}

void init_drv_ultrasonic()
{
	/*GPIO配置 PE13(Trig) PE14(Echo)*/
		//打开GPIOE时钟
		RCC->AHB4ENR|=(1<<4);
		os_delay(0.01);

		//PE13推挽输出
		set_register( GPIOE->MODER, 1, 13*2, 2 );
		set_register( GPIOE->OSPEEDR, 0, 13*2, 2 );
		set_register( GPIOE->PUPDR, 0, 13*2, 2 );
		
		//PE14复用功能开漏上拉
		GPIOE->OTYPER |= (1<<14);
		set_register( GPIOE->MODER, 2, 14*2, 2 );
		set_register( GPIOE->AFR[1], 1, 14*4-32, 4 );
		set_register( GPIOE->PUPDR, 1, 14*2, 2 );
	/*GPIO配置 PE13(Trig) PE14(Echo)*/
	
	PullDn_Trig;
	
	/*TIM1配置*/
//		//打开TIM1电源
//		RCC->APB2ENR |= (1<<0);
//		os_delay(0.01);
//		
//		TIM1->PSC = (APB2TIMERCLK/500e+3)-1;	//500khz
//		TIM1->ARR = 50000;	//0.1秒周期
//		
//		TIM1->CCMR2 = (1<<12) | (0b01<<8)  |  (1<<4) | (0b10<<0);
//		TIM1->SMCR = (0b011<<4) | (1<<16);
//		TIM1->CCER = (0<<15) | (1<<13) | (1<<12);	
//		TIM1->EGR = (1<<0);
//		TIM1->DIER = (1<<4);
//		NVIC_SetPriority(TIM1_CC_IRQn,4);
//		NVIC_EnableIRQ(TIM1_CC_IRQn);		
//		TIM1->CR1 = (1<<3) | (1<<0);
	htim1.Instance = TIM1;
	htim1.Init.Prescaler = (APB2TIMERCLK/500e+3)-1;	//500khz
	htim1.Init.CounterMode = TIM_COUNTERMODE_UP;
	htim1.Init.Period = 50000;	//0.1秒周期
	htim1.Init.ClockDivision = TIM_CLOCKDIVISION_DIV1;
	htim1.Init.RepetitionCounter = 0;
	htim1.Init.AutoReloadPreload = TIM_AUTORELOAD_PRELOAD_DISABLE;
	HAL_TIM_IC_Init(&htim1);
	
	TIM_MasterConfigTypeDef sMasterConfig = {0};
	sMasterConfig.MasterOutputTrigger = TIM_TRGO_RESET;
	sMasterConfig.MasterOutputTrigger2 = TIM_TRGO2_RESET;
	sMasterConfig.MasterSlaveMode = TIM_MASTERSLAVEMODE_DISABLE;
	HAL_TIMEx_MasterConfigSynchronization(&htim1, &sMasterConfig);
	
	TIM_IC_InitTypeDef sConfigIC = {0};
	sConfigIC.ICPolarity = TIM_INPUTCHANNELPOLARITY_RISING;
	sConfigIC.ICSelection = TIM_ICSELECTION_DIRECTTI;
	sConfigIC.ICPrescaler = TIM_ICPSC_DIV1;
	sConfigIC.ICFilter = 0;
	HAL_TIM_IC_ConfigChannel(&htim1, &sConfigIC, TIM_CHANNEL_4);
	
	NVIC_SetPriority(TIM1_CC_IRQn, 4);
	NVIC_EnableIRQ(TIM1_CC_IRQn);	
	HAL_TIM_IC_Start_IT(&htim1,TIM_CHANNEL_4);
	
	/*TIM1配置*/
	
	//注册传感器
	sensor_key = PositionSensorRegister( default_ultrasonic_sensor_index , \
										"Ultrasonic" ,\
										Position_Sensor_Type_RangePositioning , \
										Position_Sensor_DataType_s_z , \
										Position_Sensor_frame_ENU , \
										0.05 , //延时
										0 ,	//xy信任度
										0 //z信任度
										);
	
	//定时采样
	UltrasonicTimer = xTimerCreate( "UltraT", 1, pdFALSE, 0, UltrasonicTimerCallback );
	xTimerStart( UltrasonicTimer, 0 );
}